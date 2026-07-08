import type { TrackedTarget } from '../../types';

export type ScreenTimeAuthorization = 'authorized' | 'authorizedLimited' | 'denied' | 'notDetermined' | 'unavailable';

export type ScreenTimeUsage = {
  targetId: string;
  minutes: number;
  source: 'device' | 'website' | 'manual' | 'mock';
  rawMilliseconds?: number;
};

export type NativeDigestSchedule = {
  hour: number;
  minute: number;
  hourlyValue: number;
  currencySymbol: string;
  targets: TrackedTarget[];
};

export type ScreenTimeProvider = {
  kind: 'native' | 'mock';
  getAuthorizationStatus: () => Promise<ScreenTimeAuthorization>;
  requestAuthorization: () => Promise<ScreenTimeAuthorization>;
  openSettings?: () => Promise<void>;
  scheduleDailyDigest?: (schedule: NativeDigestSchedule) => Promise<boolean>;
  cancelDailyDigest?: () => Promise<void>;
  getDailyUsage: (date: Date, targets: TrackedTarget[]) => Promise<ScreenTimeUsage[]>;
};
