import { requireNativeModule } from 'expo-modules-core';

export type ScreenTimeAuthorization = 'authorized' | 'authorizedLimited' | 'denied' | 'notDetermined' | 'unavailable';

export type NativeTargetGroup = {
  id: string;
  name: string;
  type: 'app' | 'website';
  enabled?: boolean;
  historyMinutes?: number;
  remoteMinutes?: number;
  androidPackageNames?: string[];
  iosBundleIdentifiers?: string[];
  macosBundleIdentifiers?: string[];
  domains?: string[];
};

export type NativeUsage = {
  targetId: string;
  type: 'app' | 'website';
  identifier: string;
  name: string;
  displayName?: string;
  category?: string;
  minutes: number;
  source: 'device' | 'website';
  rawMilliseconds?: number;
  sourceMinutes?: Partial<Record<'mac' | 'web' | 'mobile', number>>;
};

export type NativeDetailedUsage = {
  kind: 'application' | 'webDomain';
  identifier: string;
  displayName?: string;
  category?: string;
  deviceName?: string;
  deviceModel?: string;
  startMs?: number;
  endMs?: number;
  durationMs: number;
  minutes: number;
  pickups?: number;
  notifications?: number;
};

export type ScrollCostScreenTimeModule = {
  getAuthorizationStatus(): Promise<ScreenTimeAuthorization>;
  requestAuthorization(): Promise<ScreenTimeAuthorization>;
  openSettings(): Promise<void>;
  getDailyUsage(startMs: number, endMs: number): Promise<NativeUsage[]>;
  getDetailedUsage?(startMs: number, endMs: number): Promise<NativeDetailedUsage[]>;
  scheduleDailyDigest(hour: number, minute: number, hourlyValue: number, currencySymbol: string, targets: NativeTargetGroup[]): Promise<boolean>;
  cancelDailyDigest(): Promise<void>;
};

export default requireNativeModule<ScrollCostScreenTimeModule>('ScrollCostScreenTime');
