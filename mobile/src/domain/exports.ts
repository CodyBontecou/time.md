import {
  allUsageSources,
  attributeBrowserMinutesToWeb,
  emptySourceMinutes,
  isBrowserTarget,
  localDayKey,
  parseLocalDay,
  sumSourceMinutes,
  type UsageArchive,
} from './usageFilters';
import type { BrowserHistoryImportSummary } from '../services/browserHistory';
import type { ScreenTimeAuthorization, ScreenTimeDetailedUsage } from '../services/screenTime';
import type { RemoteDailyUsageResponse } from '../services/sync';
import type { TrackedTarget, UsageSource, UsageSourceMinutes } from '../types';

export type ExportFormat = 'json' | 'csv' | 'yaml' | 'markdown' | 'obsidian';
export type ExportMode = 'general' | 'extensive' | 'custom';
export type ExportRangePreset = 'today' | 'week' | 'month' | 'year' | 'custom';
export type ExportSection = 'summary' | 'apps' | 'websites' | 'trends' | 'hourlyActivity' | 'rawScreenTime';

export const exportFormatLabels: Record<ExportFormat, string> = {
  json: 'JSON',
  csv: 'CSV',
  yaml: 'YAML',
  markdown: 'Markdown',
  obsidian: 'Obsidian',
};

export const exportSectionLabels: Record<ExportSection, string> = {
  summary: 'Summary',
  apps: 'Applications',
  websites: 'Websites',
  trends: 'Daily Trends',
  hourlyActivity: 'Hourly Activity',
  rawScreenTime: 'Raw Screen Time',
};

export const generalExportSections: ExportSection[] = ['summary', 'apps', 'websites', 'trends'];
export const allExportSections: ExportSection[] = [...generalExportSections, 'hourlyActivity', 'rawScreenTime'];

export type ExportDateRange = { startDay: string; endDay: string };

export type ExportConfiguration = {
  format: ExportFormat;
  sources: UsageSource[];
  sections: ExportSection[];
  dateRange: ExportDateRange;
  includeExcludedTargets: boolean;
};

type ExportTargetRow = {
  id: string;
  name: string;
  subtitle: string;
  enabled: boolean;
  minutes: number;
  sourceMinutes: UsageSourceMinutes;
};

type ExportTrendRow = { date: string; minutes: number; sourceMinutes: UsageSourceMinutes };
type ExportHourlyRow = { hour: number; label: string; mobileMinutes: number };

type ExportPayload = {
  schema: 'tech.isolated.timemd.mobile.usage-export.v3';
  app: 'time.md mobile';
  generatedAt: string;
  configuration: {
    dateRange: ExportDateRange;
    sources: UsageSource[];
    sections: ExportSection[];
    includeExcludedTargets: boolean;
  };
  settings?: {
    dailyLimitMinutes: number;
    digestTime: string;
  };
  summary?: {
    totalMinutes: number;
    averageDailyMinutes: number;
    coveredDays: number;
    targetCount: number;
  };
  applications?: ExportTargetRow[];
  websites?: ExportTargetRow[];
  dailyTrends?: ExportTrendRow[];
  hourlyActivity?: ExportHourlyRow[];
  rawScreenTime?: Array<ScreenTimeDetailedUsage & { matchedTargetIds: string[] }>;
  browserHistoryImport?: BrowserHistoryImportSummary | null;
  cloudSync?: {
    localDate: string;
    generatedAtMs: number;
    totals: RemoteDailyUsageResponse['totals'];
  } | null;
  platform: string;
  provider: 'native' | 'mock';
  authorization: ScreenTimeAuthorization;
};

export type BuildExportPayloadInput = {
  archive: UsageArchive;
  authorization: ScreenTimeAuthorization;
  cloudSyncSummary: RemoteDailyUsageResponse | null;
  configuration: ExportConfiguration;
  detailedUsage: ScreenTimeDetailedUsage[];
  digestLabel: string;
  generatedAt: Date;
  historyImportSummary: BrowserHistoryImportSummary | null;
  limitMinutes: number;
  platform: string;
  providerKind: 'native' | 'mock';
  targets: TrackedTarget[];
};

export function exportDateRangeForPreset(preset: Exclude<ExportRangePreset, 'custom'>, today: Date = new Date()): ExportDateRange {
  const end = new Date(today);
  end.setHours(12, 0, 0, 0);
  const start = new Date(end);
  const days = preset === 'today' ? 1 : preset === 'week' ? 7 : preset === 'month' ? 30 : 365;
  start.setDate(start.getDate() - (days - 1));
  return { startDay: localDayKey(start), endDay: localDayKey(end) };
}

export function isValidExportDateRange(range: ExportDateRange): boolean {
  const pattern = /^\d{4}-\d{2}-\d{2}$/;
  if (!pattern.test(range.startDay) || !pattern.test(range.endDay) || range.startDay > range.endDay) {
    return false;
  }
  const start = parseLocalDay(range.startDay);
  const end = parseLocalDay(range.endDay);
  return localDayKey(start) === range.startDay && localDayKey(end) === range.endDay;
}

function dayKeys(range: ExportDateRange): string[] {
  const start = parseLocalDay(range.startDay);
  const end = parseLocalDay(range.endDay);
  const result: string[] = [];
  for (const date = new Date(start); date <= end && result.length < 3660; date.setDate(date.getDate() + 1)) {
    result.push(localDayKey(date));
  }
  return result;
}

function selectedSourceMinutes(minutes: Partial<UsageSourceMinutes>, sources: ReadonlySet<UsageSource>): UsageSourceMinutes {
  const selected = emptySourceMinutes();
  for (const source of allUsageSources) {
    if (sources.has(source)) selected[source] = Math.max(0, Number(minutes[source]) || 0);
  }
  return selected;
}

function rawRecordSource(record: ScreenTimeDetailedUsage, matchedTargets: TrackedTarget[]): UsageSource {
  if (record.kind === 'webDomain' || matchedTargets.some(isBrowserTarget)) return 'web';
  return record.deviceModel?.toLowerCase() === 'mac' ? 'mac' : 'mobile';
}

function recordMatchedTargetIds(record: ScreenTimeDetailedUsage, targets: TrackedTarget[]): string[] {
  const identifier = record.identifier.trim().toLowerCase();
  return targets.filter((target) => {
    if (record.kind === 'webDomain') {
      const domain = identifier.replace(/^www\./, '');
      return (target.domains ?? []).some((candidate) => {
        const normalized = candidate.trim().toLowerCase().replace(/^www\./, '');
        return domain === normalized || domain.endsWith(`.${normalized}`);
      });
    }
    return [
      ...(target.iosBundleIdentifiers ?? []),
      ...(target.macosBundleIdentifiers ?? []),
      ...(target.androidPackageNames ?? []),
    ].some((candidate) => candidate.trim().toLowerCase() === identifier);
  }).map((target) => target.id);
}

export function buildUsageExportPayload(input: BuildExportPayloadInput): ExportPayload {
  const { configuration } = input;
  const sources = new Set(configuration.sources);
  const keys = dayKeys(configuration.dateRange);
  const definitions = new Map(input.targets.map((target) => [target.id, target]));
  const aggregate = new Map<string, ExportTargetRow & { type: TrackedTarget['type'] }>();
  const trends: ExportTrendRow[] = [];
  const hourly = Array.from({ length: 24 }, () => 0);
  let coveredDays = 0;

  for (const date of keys) {
    const snapshot = input.archive[date];
    const daySources = emptySourceMinutes();
    if (snapshot) {
      const observed = new Set(snapshot.observedSources);
      snapshot.targets.forEach((target) => allUsageSources.forEach((source) => {
        if (target.sourceMinutes[source] > 0) observed.add(source);
      }));
      if (configuration.sources.some((source) => observed.has(source))) coveredDays += 1;
      const hasIncludedBrowserUsage = sources.has('web') && snapshot.targets.some((archived) => {
        const identity = definitions.get(archived.id) ?? archived;
        const enabled = definitions.get(archived.id)?.enabled ?? archived.enabled;
        const sourceMinutes = attributeBrowserMinutesToWeb(identity, archived.sourceMinutes);
        return (configuration.includeExcludedTargets || enabled) && isBrowserTarget(identity) && sourceMinutes.web > 0;
      });

      for (const archived of snapshot.targets) {
        const definition = definitions.get(archived.id);
        const enabled = definition?.enabled ?? archived.enabled;
        if (!configuration.includeExcludedTargets && !enabled) continue;
        const identity = definition ?? archived;
        const attributed = attributeBrowserMinutesToWeb(identity, archived.sourceMinutes);
        const selected = selectedSourceMinutes(attributed, sources);
        const minutes = sumSourceMinutes(selected);
        if (minutes <= 0) continue;
        allUsageSources.forEach((source) => {
          // Browser duration is authoritative for totals, while domain rows remain
          // available as a non-additive breakdown in the Websites section.
          if (!(source === 'web' && hasIncludedBrowserUsage && archived.type === 'website')) {
            daySources[source] += selected[source];
          }
        });
        const existing = aggregate.get(archived.id);
        if (existing) {
          existing.minutes += minutes;
          allUsageSources.forEach((source) => { existing.sourceMinutes[source] += selected[source]; });
        } else {
          aggregate.set(archived.id, {
            id: archived.id,
            type: archived.type,
            name: identity.name,
            subtitle: identity.subtitle,
            enabled,
            minutes,
            sourceMinutes: selected,
          });
        }
      }
      if (sources.has('mobile')) snapshot.hourlyMobileMinutes.forEach((minutes, hour) => { hourly[hour] += minutes; });
    }
    const minutes = sumSourceMinutes(daySources);
    trends.push({ date, minutes, sourceMinutes: daySources });
  }

  const rows = [...aggregate.values()].sort((a, b) => b.minutes - a.minutes || a.name.localeCompare(b.name));
  const totalMinutes = trends.reduce((sum, row) => sum + row.minutes, 0);
  const selectedSections = new Set(configuration.sections.filter(
    (section) => section !== 'hourlyActivity' || sources.has('mobile'),
  ));
  const rawScreenTime = input.detailedUsage.flatMap((record) => {
    const matchedTargetIds = recordMatchedTargetIds(record, input.targets);
    const matchedTargets = matchedTargetIds.flatMap((id) => definitions.get(id) ?? []);
    if (!sources.has(rawRecordSource(record, matchedTargets))) return [];
    if (!configuration.includeExcludedTargets && matchedTargets.length > 0 && matchedTargets.every((target) => !target.enabled)) return [];
    return [{ ...record, matchedTargetIds }];
  });

  return {
    schema: 'tech.isolated.timemd.mobile.usage-export.v3',
    app: 'time.md mobile',
    generatedAt: input.generatedAt.toISOString(),
    configuration: {
      dateRange: configuration.dateRange,
      sources: allUsageSources.filter((source) => sources.has(source)),
      sections: allExportSections.filter((section) => selectedSections.has(section)),
      includeExcludedTargets: configuration.includeExcludedTargets,
    },
    settings: selectedSections.has('summary') ? {
      dailyLimitMinutes: input.limitMinutes,
      digestTime: input.digestLabel,
    } : undefined,
    summary: selectedSections.has('summary') ? {
      totalMinutes,
      averageDailyMinutes: coveredDays > 0 ? totalMinutes / coveredDays : 0,
      coveredDays,
      targetCount: rows.length,
    } : undefined,
    applications: selectedSections.has('apps') ? rows.filter((row) => row.type === 'app').map(({ type: _type, ...row }) => row) : undefined,
    websites: selectedSections.has('websites') ? rows.filter((row) => row.type === 'website').map(({ type: _type, ...row }) => row) : undefined,
    dailyTrends: selectedSections.has('trends') ? trends : undefined,
    hourlyActivity: selectedSections.has('hourlyActivity') && sources.has('mobile')
      ? hourly.map((mobileMinutes, hour) => ({ hour, label: `${String(hour).padStart(2, '0')}:00`, mobileMinutes }))
      : undefined,
    rawScreenTime: selectedSections.has('rawScreenTime') ? rawScreenTime : undefined,
    browserHistoryImport: sources.has('web') ? input.historyImportSummary : undefined,
    cloudSync: sources.has('mac') && input.cloudSyncSummary ? {
      localDate: input.cloudSyncSummary.localDate,
      generatedAtMs: input.cloudSyncSummary.generatedAtMs,
      totals: input.cloudSyncSummary.totals,
    } : sources.has('mac') ? null : undefined,
    platform: input.platform,
    provider: input.providerKind,
    authorization: input.authorization,
  };
}

function scalar(value: unknown): string {
  if (value === null) return 'null';
  if (typeof value === 'string') return JSON.stringify(value);
  if (typeof value === 'number' || typeof value === 'boolean') return String(value);
  return JSON.stringify(value);
}

function yaml(value: unknown, depth = 0): string {
  const indent = '  '.repeat(depth);
  if (Array.isArray(value)) {
    if (value.length === 0) return `${indent}[]`;
    return value.map((item) => {
      if (item !== null && typeof item === 'object') return `${indent}-\n${yaml(item, depth + 1)}`;
      return `${indent}- ${scalar(item)}`;
    }).join('\n');
  }
  if (value !== null && typeof value === 'object') {
    const entries = Object.entries(value).filter(([, item]) => item !== undefined);
    if (entries.length === 0) return `${indent}{}`;
    return entries.map(([key, item]) => {
      if (item !== null && typeof item === 'object') return `${indent}${key}:\n${yaml(item, depth + 1)}`;
      return `${indent}${key}: ${scalar(item)}`;
    }).join('\n');
  }
  return `${indent}${scalar(value)}`;
}

function csvCell(value: unknown): string {
  const text = typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value ?? '');
  return `"${text.replace(/"/g, '""')}"`;
}

function csvTable(title: string, rows: Array<Record<string, unknown>>): string {
  if (rows.length === 0) return `# ${title}\n`;
  const headers = [...new Set(rows.flatMap((row) => Object.keys(row)))];
  return [`# ${title}`, headers.map(csvCell).join(','), ...rows.map((row) => headers.map((header) => csvCell(row[header])).join(','))].join('\n');
}

function markdownTable(rows: Array<Record<string, unknown>>): string {
  if (rows.length === 0) return '_No data._';
  const headers = [...new Set(rows.flatMap((row) => Object.keys(row)))];
  const clean = (value: unknown) => (typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value ?? '')).replace(/\|/g, '\\|').replace(/\n/g, ' ');
  return [`| ${headers.join(' | ')} |`, `| ${headers.map(() => '---').join(' | ')} |`, ...rows.map((row) => `| ${headers.map((header) => clean(row[header])).join(' | ')} |`)].join('\n');
}

function payloadTables(payload: ExportPayload): Array<[string, Array<Record<string, unknown>>]> {
  const tables: Array<[string, Array<Record<string, unknown>>]> = [];
  if (payload.summary) tables.push(['Summary', [payload.summary]]);
  if (payload.applications) tables.push(['Applications', payload.applications]);
  if (payload.websites) tables.push(['Websites', payload.websites]);
  if (payload.dailyTrends) tables.push(['Daily Trends', payload.dailyTrends]);
  if (payload.hourlyActivity) tables.push(['Hourly Activity', payload.hourlyActivity]);
  if (payload.rawScreenTime) tables.push(['Raw Screen Time', payload.rawScreenTime]);
  return tables;
}

export function renderUsageExport(payload: ExportPayload, format: ExportFormat): string {
  if (format === 'json') return JSON.stringify(payload, null, 2);
  if (format === 'yaml') return `${yaml(payload)}\n`;
  if (format === 'obsidian') return `---\n${yaml(payload)}\n---\n`;
  if (format === 'csv') {
    const metadata = `# time.md mobile export\n# generatedAt: ${payload.generatedAt}\n# sources: ${payload.configuration.sources.join(', ')}\n`;
    return `${metadata}\n${payloadTables(payload).map(([title, rows]) => csvTable(title, rows)).join('\n\n')}\n`;
  }
  const sourceLabel = payload.configuration.sources.map((source) => source[0].toUpperCase() + source.slice(1)).join(', ');
  return [
    '# time.md Usage Export',
    '',
    `Generated ${payload.generatedAt}`,
    `Sources: ${sourceLabel}`,
    `Date range: ${payload.configuration.dateRange.startDay} – ${payload.configuration.dateRange.endDay}`,
    '',
    ...payloadTables(payload).flatMap(([title, rows]) => [`## ${title}`, '', markdownTable(rows), '']),
  ].join('\n');
}

export function exportExtension(format: ExportFormat): string {
  return format === 'markdown' || format === 'obsidian' ? 'md' : format;
}
