const { AndroidConfig, createRunOncePlugin, withAndroidManifest, withEntitlementsPlist } = require('@expo/config-plugins');

const pkg = require('./package.json');

function addAndroidPermission(androidManifest, permissionName) {
  const permissions = androidManifest.manifest['uses-permission'] || [];
  const exists = permissions.some((permission) => permission.$?.['android:name'] === permissionName);

  if (!exists) {
    permissions.push({ $: { 'android:name': permissionName } });
    androidManifest.manifest['uses-permission'] = permissions;
  }

  return androidManifest;
}

function cloudKitContainerIdentifier(config) {
  return config.extra?.timeMdCloudKitContainer ?? 'iCloud.com.bontecou.time.md';
}

function withScrollCostScreenTime(config) {
  config = withAndroidManifest(config, (config) => {
    config.modResults = addAndroidPermission(config.modResults, 'android.permission.PACKAGE_USAGE_STATS');
    AndroidConfig.Permissions.ensurePermissions(config.modResults, [
      'android.permission.POST_NOTIFICATIONS',
      'android.permission.RECEIVE_BOOT_COMPLETED',
    ]);
    return config;
  });

  config = withEntitlementsPlist(config, (config) => {
    config.modResults['com.apple.developer.family-controls'] = true;
    config.modResults['com.apple.developer.family-controls.app-and-website-usage'] = true;
    config.modResults['com.apple.developer.icloud-services'] = ['CloudKit'];
    config.modResults['com.apple.developer.icloud-container-identifiers'] = [cloudKitContainerIdentifier(config)];
    return config;
  });

  return config;
}

module.exports = createRunOncePlugin(withScrollCostScreenTime, pkg.name, pkg.version);
