'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const {Readable, Transform} = require('node:stream');
const {pipeline} = require('node:stream/promises');
const {execFileSync, execFile, spawn} = require('node:child_process');
const execute = require('node:util').promisify(execFile);
const {atomicWrite} = require('./atomic-write.cjs');
const {FEED_NAME, SERVER_FEED, GITHUB_API, newer, verifyManifest} = require('./update-protocol.cjs');
const {fingerprint, allowedTarget} = require('./update-helper.cjs');

class Updater {
  constructor({root, version, appPath, publicKey, fetch = globalThis.fetch, onChange = () => {}}) {
    Object.assign(this, {root, version, appPath, publicKey, fetch, onChange});
    this.directory = path.join(root, 'Updates');
    this.state = {phase:'idle', message:'检查更新', version:null};
    this.checking = null; this.downloading = null; this.plan = null; this.timer = null; this.interval = null; this.launching = false;
    this.preparedFile = path.join(this.directory,'prepared.json');
    this.resultFile = path.join(this.directory,'last-update-result.json');
    try {this.lastResult=JSON.parse(fs.readFileSync(this.resultFile,'utf8'));} catch {}
    this.preferencesFile = path.join(root, 'update-preferences.json');
    let saved = {};
    try { saved = JSON.parse(fs.readFileSync(this.preferencesFile, 'utf8')); } catch {}
    this.source = ['auto','server','github'].includes(saved?.source) ? saved.source : 'auto';
    this.automatic = saved?.automatic !== false;
  }
  snapshot() { return {...this.state, source:this.source, automatic:this.automatic, lastResult:this.lastResult}; }
  async verify(app, version) {
    await execute(process.execPath,[path.join(__dirname,'update-helper.cjs'),'--verify-bundle',app,version],
      {env:{...process.env,ELECTRON_RUN_AS_NODE:'1'},timeout:45000,maxBuffer:1024*1024});
  }
  async restorePrepared() {
    try {
      const saved=JSON.parse(fs.readFileSync(this.preparedFile,'utf8'));
      const data=verifyManifest(saved.envelope,this.publicKey),stage=saved.stage;
      if(!newer(data.version,this.version) || path.dirname(stage)!==path.dirname(this.appPath) || !path.basename(stage).startsWith('.ai-workbench-update-') || fs.realpathSync(stage)!==stage || fs.lstatSync(stage).uid!==process.getuid())return false;
      const incoming=path.join(stage,'智进化 AI 工作台.app');await this.verify(incoming,data.version);
      this.available=data;this.prepared={stage,incoming,data};
      this.change({phase:'ready',message:'重启更新到 '+data.version,version:data.version});return true;
    }catch{return false;}
  }
  change(patch) { Object.assign(this.state, patch); this.onChange(this.snapshot()); }
  preferences(source, automatic) {
    if (!['auto','server','github'].includes(source) || typeof automatic !== 'boolean') throw new Error('更新设置无效。');
    fs.mkdirSync(this.directory, {recursive:true, mode:0o700});
    atomicWrite(this.preferencesFile, JSON.stringify({source, automatic}) + '\n');
    this.source = source; this.automatic = automatic; this.onChange(this.snapshot());
  }
  async json(url) {
    const response = await this.fetch(url, {credentials:'omit', redirect:'follow', signal:AbortSignal.timeout(10000), headers:{Accept:'application/json'}});
    if (!response.ok || Number(response.headers.get('content-length')) > 65536) throw new Error('更新服务暂不可用。');
    const chunks = []; let size = 0;
    for await (const chunk of response.body) {
      size += chunk.length; if (size > 65536) throw new Error('更新说明过大。');
      chunks.push(Buffer.from(chunk));
    }
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  }
  async github() {
    const release = await this.json(GITHUB_API);
    if (release.draft || release.prerelease) throw new Error('没有正式更新。');
    const asset = release.assets?.find(asset => asset.name === FEED_NAME);
    const prefix = 'https://github.com/Ian6733227/coze-account-browser/releases/download/';
    if (!asset?.browser_download_url?.startsWith(prefix)) throw new Error('此版本尚无自动更新说明。');
    return this.json(asset.browser_download_url);
  }
  check() {
    if (this.checking) return this.checking;
    if (this.downloading || this.state.phase === 'ready') return Promise.resolve(this.snapshot());
    this.checking = this.performCheck().finally(() => { this.checking = null; });
    return this.checking;
  }
  async performCheck() {
    if(await this.restorePrepared())return this.snapshot();
    this.change({phase:'checking', message:'正在检查更新…'});
    const sources = this.source === 'auto' ? ['server','github'] : [this.source];
    for (const source of sources) {
      try {
        const envelope = source === 'server' ? await this.json(SERVER_FEED) : await this.github();
        const data = verifyManifest(envelope, this.publicKey);
        this.available = data;this.envelope=envelope;
        const available = newer(data.version, this.version);
        this.change({phase:available ? 'available' : 'current', version:available ? data.version : null,
          message:available ? '发现新版 ' + data.version : '已是最新版本', resolvedSource:source});
        if (available || this.source !== 'auto' || source === sources.at(-1)) return this.snapshot();
      } catch { /* Auto mode tries the other signed first-party channel. */ }
    }
    if (this.state.phase === 'current') return this.snapshot();
    this.change({phase:'error', message:'暂时无法检查更新，请稍后重试。'});
    return this.snapshot();
  }
  download() {
    if (this.downloading) return this.downloading;
    if (this.state.phase === 'ready') return Promise.resolve(this.snapshot());
    if (!this.available || !newer(this.available.version, this.version)) throw new Error('请先检查新版。');
    this.downloading = this.performDownload().finally(() => { this.downloading = null; });
    return this.downloading;
  }
  async performDownload() {
    const data = this.available;
    if (!allowedTarget(this.appPath)) throw new Error('请先把应用放入应用程序目录，再使用自动安装。');
    fs.accessSync(path.dirname(this.appPath), fs.constants.W_OK);
    const stage = fs.mkdtempSync(path.join(path.dirname(this.appPath), '.ai-workbench-update-'));
    fs.chmodSync(stage, 0o700);
    const incoming = path.join(stage, '智进化 AI 工作台.app');
    this.change({phase:'downloading', message:'正在下载 ' + data.version + '…'});
    const preferred = this.state.resolvedSource === 'github' ? 'github.com' : 'soft.jiunai.tech';
    const urls = [...data.urls].sort((a,b) => Number(new URL(b).hostname === preferred) - Number(new URL(a).hostname === preferred));
    const allowed = this.source === 'auto' ? urls : urls.filter(url => new URL(url).hostname === (this.source === 'server' ? 'soft.jiunai.tech' : 'github.com'));
    let downloaded;
    try {
      for (const [index, url] of allowed.entries()) {
        const archive = path.join(stage, 'download-' + index + '.zip');
        try {
          const response = await this.fetch(url, {credentials:'omit', redirect:'follow', signal:AbortSignal.timeout(180000)});
          if (!response.ok || (response.headers.has('content-length') && Number(response.headers.get('content-length')) !== data.size)) throw new Error('下载大小不匹配。');
          const hash = crypto.createHash('sha256'); let bytes = 0;
          const meter = new Transform({transform(chunk, _encoding, callback) {
            bytes += chunk.length;
            if (bytes > data.size) return callback(new Error('下载超出预期大小。'));
            hash.update(chunk); callback(null, chunk);
          }});
          await pipeline(Readable.fromWeb(response.body), meter, fs.createWriteStream(archive, {flags:'wx', mode:0o600}));
          if (bytes !== data.size || hash.digest('hex') !== data.sha256) throw new Error('下载校验失败。');
          downloaded = archive; break;
        } catch { /* Retain partial files only inside our own private staging folder. */ }
      }
      if (!downloaded) throw new Error('下载失败，请稍后重试或切换更新来源。');
      await execute('/usr/bin/ditto', ['-x','-k',downloaded,stage], {timeout:120000});
      await this.verify(incoming, data.version);
      fs.mkdirSync(this.directory,{recursive:true,mode:0o700});
      atomicWrite(this.preparedFile,JSON.stringify({stage,envelope:this.envelope}));
      for(const name of fs.readdirSync(stage))if(/^download-\d+\.zip$/.test(name))fs.unlinkSync(path.join(stage,name));
      this.prepared = {stage, incoming, data};
      this.change({phase:'ready', message:'重启更新到 ' + data.version, version:data.version});
      return this.snapshot();
    } catch (error) {
      fs.rmSync(stage,{recursive:true,force:true}); // Only this invocation's newly created staging directory.
      this.change({phase:'error', message:error.message});
      throw error;
    }
  }
  async launchInstaller() {
    if (this.state.phase !== 'ready' || !this.prepared || this.plan || this.launching) throw new Error('更新尚未准备好。');
    this.launching = true;
    try {
      const {stage, incoming, data} = this.prepared;
      const work = fs.mkdtempSync(path.join(stage,'installer-'));
      await this.verify(incoming, data.version);
      const nonce = crypto.randomBytes(24).toString('hex');
      const started = execFileSync('/bin/ps', ['-p',String(process.pid),'-o','lstart='], {encoding:'utf8'}).trim();
      const plan = {target:this.appPath, incoming, backup:path.join(stage,'previous.app'), oldVersion:this.version,
        version:data.version, expected:fingerprint(this.appPath), pid:process.pid, started, nonce, relaunchArgs:['--data-root',this.root,...(this.testRelaunchArgs || [])], result:this.resultFile, shutdown:path.join(work,'shutdown-ok')};
      for (const name of ['update-helper.cjs','update-protocol.cjs']) fs.copyFileSync(path.join(__dirname,name),path.join(work,name));
      const planFile = path.join(work,'plan.json');
      fs.writeFileSync(planFile, JSON.stringify(plan), {mode:0o600, flag:'wx'});
      const log = fs.openSync(path.join(work,'installer.log'), 'a', 0o600);
      const child = spawn(process.execPath, [path.join(work,'update-helper.cjs'),planFile],
        {env:{...process.env,ELECTRON_RUN_AS_NODE:'1'}, detached:true, stdio:['ignore',log,log]});
      fs.closeSync(log);
      await new Promise((resolve,reject) => { child.once('spawn',resolve); child.once('error',reject); });
      child.unref();
      this.plan = plan;
      return plan;
    } finally { this.launching = false; }
  }
  confirmShutdown() {
    if (this.plan) fs.writeFileSync(this.plan.shutdown, this.plan.nonce, {mode:0o600, flag:'wx'});
  }
  start() {
    this.stop();
    if (!this.automatic) return;
    const check = async () => {
      const state = await this.check();
      if (state.phase === 'available') await this.download().catch(() => {});
    };
    this.timer = setTimeout(check, 12000);
    this.interval = setInterval(check, 6 * 60 * 60 * 1000);
    this.timer.unref(); this.interval.unref();
  }
  stop() { clearTimeout(this.timer); clearInterval(this.interval); }
}
module.exports = {Updater};
