'use strict';

const workbenchModules = Object.freeze({
  jiunai: { label: '久耐 GO', mark: 'GO', home: 'https://go.jiunai.tech/', profileSync: false },
  court: { label: '球场设计大师', mark: '球', status: '开发中', detail: '球场设计大师在线版正在开发。' },
  flooring: { label: '悬浮地板设计', mark: '地', status: '开发中', detail: '悬浮地板设计在线版正在开发。' },
  geo: { label: 'GEO 用户工作台', mark: 'GEO', status: '开发中', detail: 'GEO 用户工作台正在开发。' }
});

const platforms = Object.freeze({
  coze: { label: '扣子', home: 'https://www.coze.cn/' },
  workbuddy: { label: 'WorkBuddy', home: 'https://www.workbuddy.cn/app' },
  doubao: { label: '豆包', home: 'https://www.doubao.com/chat/' },
  aily: { label: 'Aily', home: 'https://aily.feishu.cn/' },
  qwenwork: { label: '千问办公', home: 'https://qwenwork.cn/app' },
  ...Object.fromEntries(Object.entries(workbenchModules).filter(([, module]) => module.home))
});

function knownPlatform(id) { return typeof id === 'string' && Object.hasOwn(platforms, id); }
function matchesPlatform(account, view) { return view === 'all' || (account.platform || 'coze') === view; }

module.exports = { platforms, knownPlatform, matchesPlatform, workbenchModules };
