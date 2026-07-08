export type NativeTargetGroup = {
  id: string;
  name: string;
  type: 'app' | 'website';
  androidPackageNames?: string[];
  iosBundleIdentifiers?: string[];
  domains?: string[];
};

export const androidBrowserPackages = [
  'com.android.chrome',
  'com.chrome.beta',
  'org.mozilla.firefox',
  'com.brave.browser',
  'com.microsoft.emmx',
  'com.opera.browser',
  'com.duckduckgo.mobile.android',
];
