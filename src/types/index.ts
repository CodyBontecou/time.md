export type TargetType = 'app' | 'website';

export type CurrencyCode = 'INR' | 'USD' | 'EUR' | 'GBP';

export type TrackedTarget = {
  id: string;
  type: TargetType;
  name: string;
  subtitle: string;
  icon: string;
  accent: string;
  minutes: number;
  enabled: boolean;
  deviceMinutes?: number;
  historyMinutes?: number;
  remoteMinutes?: number;
  androidPackageNames?: string[];
  iosBundleIdentifiers?: string[];
  macosBundleIdentifiers?: string[];
  domains?: string[];
};

export type UsagePoint = {
  label: string;
  minutes: number;
};
