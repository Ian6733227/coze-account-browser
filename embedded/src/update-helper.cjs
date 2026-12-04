'use strict';
const impl = process.platform === 'win32' ? require('./update-helper-win.cjs') : require('./update-helper-darwin.cjs');

async function runCli(argv = process.argv) {
  const command = argv[2];
  if (command === '--verify-bundle') {
    if (!argv[3] || !argv[4]) {
      process.exitCode = 2;
      return;
    }
    try {
      impl.verifyBundle(argv[3], argv[4], argv[5]);
    } catch (error) {
      if (error?.message) console.error(error.message);
      process.exitCode = 1;
    }
    return;
  }
  if (!command) {
    process.exitCode = 2;
    return;
  }
  try {
    await impl.main(command);
  } catch (error) {
    if (error?.message) console.error(error.message);
    process.exitCode = 1;
  }
}

if (require.main === module) {
  runCli().catch(error => {
    console.error(error?.message || String(error));
    process.exitCode = 1;
  });
}

module.exports = { ...impl, runCli };