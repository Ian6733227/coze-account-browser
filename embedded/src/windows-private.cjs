'use strict';
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');

function script(directory, create) {
  const quoted = "'" + directory.replace(/'/g, "''") + "'";
  return `$ErrorActionPreference='Stop';$p=${quoted};` +
    `$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User;` +
    (create ? `$acl=New-Object Security.AccessControl.DirectorySecurity;` +
      `$acl.SetOwner($sid);$acl.SetAccessRuleProtection($true,$false);` +
      `$rule=New-Object Security.AccessControl.FileSystemAccessRule($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow');` +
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
      { windowsHide: true, timeout: 15000, stdio: 'pipe' });
  } catch { throw new Error('本机控制目录权限不正确。'); }
}
module.exports = { check };
