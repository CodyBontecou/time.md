import { requireNativeModule } from 'expo-modules-core';

export type ScreenTimeAuthorization = 'authorized' | 'authorizedLimited' | 'denied' | 'notDetermined' | 'unavailable';

export type NativeTargetGroup = {
  id: string;
  name: string;
  type: 'app' | 'website';
  enabled?: boolean;
  historyMinutes?: number;
  androidPackageNames?: string[];
  iosBundleIdentifiers?: string[];
  domains?: string[];
};

export type NativeUsage = {
  targetId: string;
  minutes: number;
  source: 'device' | 'website';
  rawMilliseconds?: number;
};

export type ScrollCostScreenTimeModule = {
  getAuthorizationStatus(): Promise<ScreenTimeAuthorization>;
  requestAuthorization(): Promise<ScreenTimeAuthorization>;
  openSettings(): Promise<void>;
  getDailyUsage(startMs: number, endMs: number, targets: NativeTargetGroup[]): Promise<NativeUsage[]>;
  scheduleDailyDigest(hour: number, minute: number, hourlyValue: number, currencySymbol: string, targets: NativeTargetGroup[]): Promise<boolean>;
  cancelDailyDigest(): Promise<void>;
};

export default requireNativeModule<ScrollCostScreenTimeModule>('ScrollCostScreenTime');
