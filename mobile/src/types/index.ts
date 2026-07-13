export type TargetType = 'app' | 'website';

export type CurrencyCode = 'INR' | 'USD' | 'EUR' | 'GBP';

export type UsageRange = 'day' | 'week' | 'month' | 'year';

export type UsageSource = 'mac' | 'web' | 'mobile';

export type UsageSourceMinutes = Record<UsageSource, number>;

export type TrackedTarget = {
  id: string;
  type: TargetType;
  name: string;
  subtitle: string;
  icon: string;
  accent: string;
  minutes: number;
  enabled: boolean;
  /** True when this row contributes to the currently filtered dashboard view. */
  includedInFilteredTotal?: boolean;
  deviceMinutes?: number;
  historyMinutes?: number;
  remoteMinutes?: number;
  deviceSourceMinutes?: Partial<UsageSourceMinutes>;
  remoteSourceMinutes?: Partial<UsageSourceMinutes>;
  sourceMinutes?: Partial<UsageSourceMinutes>;
  androidPackageNames?: string[];
  iosBundleIdentifiers?: string[];
  macosBundleIdentifiers?: string[];
  domains?: string[];
};

export type UsagePoint = {
  label: string;
  minutes: number;
};
