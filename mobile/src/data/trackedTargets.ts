import type { TrackedTarget } from '../types';

/**
 * Production tracking is discovery-first. Native Screen Time/UsageStats and
 * browser-history imports populate the catalog at runtime.
 */
export const defaultTargets: TrackedTarget[] = [];
