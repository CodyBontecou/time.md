const fs = require('fs');
const path = require('path');
const { createRunOncePlugin, withDangerousMod } = require('@expo/config-plugins');

const pluginName = 'with-fmt-xcode-26-workaround';
const marker = `# ${pluginName}: fmt 11.0.2 uses a consteval path rejected by Xcode 26.x.`;
const insertionAnchor = '    # This is necessary for Xcode 14, because it signs resource bundles by default';

function patchPodfile(podfilePath) {
  let source = fs.readFileSync(podfilePath, 'utf8');
  if (source.includes(marker)) {
    return;
  }
  if (!source.includes(insertionAnchor)) {
    throw new Error(`${pluginName}: could not find Expo's post_install insertion point in ${podfilePath}`);
  }

  const workaround = [
    `    ${marker}`,
    "    # Keep only the fmt pod on C++17; React Native's other C++ targets remain on C++20.",
    "    # Remove this after React Native upgrades fmt to 12.1.0 or newer.",
    '    installer.pods_project.targets.each do |target|',
    "      next unless target.name == 'fmt'",
    '',
    '      target.build_configurations.each do |config|',
    "        config.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17'",
    '      end',
    '    end',
    '',
  ].join('\n');

  source = source.replace(insertionAnchor, `${workaround}${insertionAnchor}`);
  fs.writeFileSync(podfilePath, source);
}

function withFmtXcode26Workaround(config) {
  return withDangerousMod(config, [
    'ios',
    async (config) => {
      patchPodfile(path.join(config.modRequest.platformProjectRoot, 'Podfile'));
      return config;
    },
  ]);
}

module.exports = createRunOncePlugin(withFmtXcode26Workaround, pluginName, '1.0.0');
