import type { TrackedTarget } from '../../types';

export type BrowserHistoryVisit = {
  url: string;
  title?: string;
  visitedAt?: Date;
  durationMs?: number;
};

export type BrowserHistoryTargetEstimate = {
  targetId: string;
  minutes: number;
  visits: number;
  domains: string[];
};

export type BrowserHistoryImportSummary = {
  fileName: string;
  source: 'csv' | 'json' | 'html' | 'text';
  totalVisits: number;
  datedVisits: number;
  visitsForSelectedDay: number;
  matchedVisits: number;
  unmatchedVisits: number;
  estimatedMinutes: number;
  selectedDayLabel: string;
};

export type BrowserHistoryImportResult = {
  summary: BrowserHistoryImportSummary;
  estimates: BrowserHistoryTargetEstimate[];
  minutesByTargetId: Record<string, number>;
};

export type BrowserHistoryParserInput = {
  content: string;
  fileName: string;
  selectedDate: Date;
  targets: TrackedTarget[];
};
