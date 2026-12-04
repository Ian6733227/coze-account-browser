'use strict';
// Electron treats .asar files as virtual directories, even in RUN_AS_NODE mode.
// Integrity checks and runtime copies must operate on physical archive bytes.
try { module.exports = require('original-fs'); }
catch (error) {
  if (error.code !== 'MODULE_NOT_FOUND') throw error;
  module.exports = require('node:fs');
}
