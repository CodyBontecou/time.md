const fs = require('fs');
const path = require('path');
const {
  createRunOncePlugin,
  withDangerousMod,
  withXcodeProject,
} = require('@expo/config-plugins');

const pluginName = 'with-ios-debug-bundle-fallback';
const bundlePhaseName = 'Bundle React Native code and images';
const bundlePhaseMarker = `# ${pluginName}: embed a physical-device Debug bundle when enabled.`;

function findAppDelegate(iosRoot) {
  const entries = fs.readdirSync(iosRoot, { withFileTypes: true });

  for (const entry of entries) {
    if (!entry.isDirectory() || entry.name.endsWith('.xcodeproj') || entry.name.endsWith('.xcworkspace') || entry.name === 'Pods') {
      continue;
    }

    const candidate = path.join(iosRoot, entry.name, 'AppDelegate.swift');
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }

  return null;
}

function patchAppDelegate(appDelegatePath) {
  let source = fs.readFileSync(appDelegatePath, 'utf8');
  const metroOnly = '    return RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: ".expo/.virtual-metro-entry")';
  const withFallback = `${metroOnly}\n      ?? Bundle.main.url(forResource: "main", withExtension: "jsbundle")`;

  if (source.includes(withFallback)) {
    return;
  }

  if (!source.includes(metroOnly)) {
    throw new Error(`${pluginName}: could not find the Debug bundle URL line in ${appDelegatePath}`);
  }

  source = source.replace(metroOnly, withFallback);
  fs.writeFileSync(appDelegatePath, source);
}

function parseShellScript(value) {
  try {
    return JSON.parse(value);
  } catch (error) {
    throw new Error(`${pluginName}: could not parse the Xcode bundle phase script: ${error.message}`);
  }
}

function patchBundlePhase(project) {
  const phases = project.hash.project.objects.PBXShellScriptBuildPhase;
  const bundlePhase = Object.entries(phases).find(([key, phase]) => {
    if (key.endsWith('_comment') || !phase || typeof phase !== 'object') {
      return false;
    }

    return phase.name?.replace(/^"|"$/g, '') === bundlePhaseName;
  })?.[1];

  if (!bundlePhase) {
    throw new Error(`${pluginName}: Xcode phase "${bundlePhaseName}" not found`);
  }

  const script = parseShellScript(bundlePhase.shellScript);
  if (script.includes(bundlePhaseMarker)) {
    return;
  }

  const skipDebugBundle = [
    'if [[ "$CONFIGURATION" = *Debug* ]]; then',
    '  export SKIP_BUNDLING=1',
    'fi',
    '',
  ].join('\n');
  if (!script.includes(skipDebugBundle)) {
    throw new Error(`${pluginName}: could not find Expo's Debug bundle guard in the Xcode bundle phase`);
  }

  const embedDebugBundle = [
    bundlePhaseMarker,
    '# Expo owns .xcode.env.updates and removes it during pod install, so this must live',
    '# in the build phase. Set SCROLLCOST_EMBED_DEBUG_BUNDLE=0 for Metro-only Debug builds.',
    'if [[ "$CONFIGURATION" = *Debug* && "${SCROLLCOST_EMBED_DEBUG_BUNDLE:-1}" = "1" ]]; then',
    '  unset SKIP_BUNDLING',
    'fi',
    '',
  ].join('\n');

  bundlePhase.shellScript = JSON.stringify(
    script.replace(skipDebugBundle, `${skipDebugBundle}${embedDebugBundle}`),
  );
}

function withIosDebugBundleFallback(config) {
  config = withXcodeProject(config, (config) => {
    patchBundlePhase(config.modResults);
    return config;
  });

  return withDangerousMod(config, [
    'ios',
    async (config) => {
      const iosRoot = config.modRequest.platformProjectRoot;
      const appDelegatePath = findAppDelegate(iosRoot);
      if (!appDelegatePath) {
        throw new Error(`${pluginName}: AppDelegate.swift not found under ${iosRoot}`);
      }
      patchAppDelegate(appDelegatePath);

      return config;
    },
  ]);
}

module.exports = createRunOncePlugin(withIosDebugBundleFallback, pluginName, '1.0.0');
