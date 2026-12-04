'use strict';
const {shellEnv}=require('./windows-shell.cjs');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');

function script(directory, create) {
  const quoted = "'" + directory.replace(/'/g, "''") + "'";
  return `$ErrorActionPreference='Stop';$p=${quoted};` +
    `$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User;` +
    (create ? `$acl=[System.Security.AccessControl.DirectorySecurity]::new();` +
      `$acl.SetOwner($sid);$acl.SetAccessRuleProtection($true,$false);` +
      `$rule=[System.Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow');` +
      `$acl.AddAccessRule($rule);Set-Acl -LiteralPath $p -AclObject $acl;` : '') +
    `$acl=Get-Acl -LiteralPath $p;` +
    `if($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $sid.Value -or -not $acl.AreAccessRulesProtected){throw 'Unsafe control directory owner or inheritance'};` +
    `foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){` +
    `if($r.AccessControlType -eq 'Allow' -and $r.IdentityReference.Value -ne $sid.Value){throw 'Unsafe control directory access'}}`;
}

function check(directory, create = false) {
  const stat = fs.lstatSync(directory);
  if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('本机控制目录权限不正确。');
  try {
    execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script(directory, create)],
      { env:shellEnv(), windowsHide: true, timeout: 15000, stdio: 'pipe' });
  } catch (cause) { throw new Error('本机控制目录权限不正确。', { cause }); }
}
// Elevated Windows creates files with Administrators ownership. This read-only
// metadata checker accepts that owner only for an elevated administrator.
// The live control-directory check above still requires the exact user SID.
function own(file) {
  const q = "'" + file.replace(/'/g, "''") + "'";
  try {
    execFileSync('powershell.exe', ['-NoProfile','-NonInteractive','-Command',
      `$ErrorActionPreference='Stop';$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;` +
      `$owner=(Get-Acl -LiteralPath ${q}).GetOwner([Security.Principal.SecurityIdentifier]).Value;` +
      `$isAdmin=([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator);` +
      `if($owner -ne $sid -and -not($owner -eq 'S-1-5-32-544' -and $isAdmin)){exit 1}`],
      {env:shellEnv(),timeout:15000,windowsHide:true,stdio:'pipe'});
    return true;
  } catch { return false; }
}
module.exports = { check, own };
