'use strict';
const path=require('node:path');
// A PowerShell 7 parent exports module paths incompatible with powershell.exe 5.1.
// Select the operating system's built-in modules for this child only.
function shellEnv() {
  const env=Object.fromEntries(Object.entries(process.env).filter(([key])=>key.toLowerCase()!=='psmodulepath'));
  const systemRoot=process.env.SystemRoot || process.env.WINDIR;
  if(!systemRoot)throw new Error('Windows 系统目录不可用。');
  env.PSModulePath=path.join(systemRoot,'System32','WindowsPowerShell','v1.0','Modules');
  return env;
}
module.exports={shellEnv};
