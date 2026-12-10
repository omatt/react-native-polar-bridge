const path = require('path');
const { getDefaultConfig, mergeConfig } = require('@react-native/metro-config');
const pkg = require('../package.json');

const root = path.resolve(__dirname, '..');

module.exports = mergeConfig(getDefaultConfig(__dirname), {
  watchFolders: [root],
  resolver: {
    resolveRequest(context, moduleName, platform) {
      const target = moduleName === pkg.name
        ? path.resolve(root, pkg.source)
        : moduleName;
      return context.resolveRequest(context, target, platform);
    },
  },
});
