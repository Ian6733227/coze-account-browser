'use strict';
const fs=require('node:fs'),path=require('node:path');
const {run}=require('./windows-update-e2e.cjs');
const dist=path.join(__dirname,'../dist');
run(path.join(dist,'智进化 AI 聚合工作台'),path.join(dist,'ZhijinhuaAIWorkbench-2.4.15-update-windows-x64.zip')).then(result=>{
 fs.writeFileSync(path.join(dist,'windows-update-e2e.json'),JSON.stringify(result,null,2));console.log(JSON.stringify(result));
}).catch(error=>{console.error(error.stack);process.exitCode=1;});
