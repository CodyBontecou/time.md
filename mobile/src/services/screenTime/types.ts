import type { TrackedTarget, UsageSourceMinutes } from '../../types';

export type ScreenTimeAuthorization = 'authorized' | 'authorizedLimited' | 'denied' | 'notDetermined' | 'unavailable';

export type ScreenTimeUsage = {
  targetId: string;
  type: 'app' | 'website';
  identifier: string;
  name: string;
  displayName?: string;
  category?: string;
  minutes: number;
  source: 'device' | 'website' | 'manual' | 'mock';
  rawMilliseconds?: number;
  sourceMinutes?: Partial<UsageSourceMinutes>;
};

export type ScreenTimeDetailedUsage = {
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
  getDailyUsage: (date: Date) => Promise<ScreenTimeUsage[]>;
  getDetailedUsage?: (date: Date) => Promise<ScreenTimeDetailedUsage[]>;
};
