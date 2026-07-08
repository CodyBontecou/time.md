import type { TrackedTarget } from '../../types';
import type {
  BrowserHistoryImportResult,
  BrowserHistoryParserInput,
  BrowserHistoryTargetEstimate,
  BrowserHistoryVisit,
} from './types';

const DEFAULT_UNDATED_VISIT_MS = 60 * 1000;
const MAX_INFERRED_VISIT_MS = 5 * 60 * 1000;
const MAX_EXPLICIT_VISIT_MS = 60 * 60 * 1000;

const urlRegex = /https?:\/\/[^\s"'<>]+/gi;

export function parseBrowserHistory({ content, fileName, selectedDate, targets }: BrowserHistoryParserInput): BrowserHistoryImportResult {
  const source = detectSource(fileName, content);
  const visits = parseVisits(content, source);
  const selectedVisits = visitsForDate(visits, selectedDate);
  const estimates = estimateHistoryMinutes(selectedVisits, targets);
  const minutesByTargetId = estimates.reduce<Record<string, number>>((accumulator, estimate) => {
    accumulator[estimate.targetId] = estimate.minutes;
    return accumulator;
  }, {});
  const matchedVisits = estimates.reduce((total, estimate) => total + estimate.visits, 0);
  const estimatedMinutes = estimates.reduce((total, estimate) => total + estimate.minutes, 0);
  const datedVisits = visits.filter((visit) => visit.visitedAt).length;

  return {
    summary: {
      fileName,
      source,
      totalVisits: visits.length,
      datedVisits,
      visitsForSelectedDay: selectedVisits.length,
      matchedVisits,
      unmatchedVisits: Math.max(0, selectedVisits.length - matchedVisits),
      estimatedMinutes,
      selectedDayLabel: selectedDate.toLocaleDateString(undefined, { month: 'short', day: 'numeric' }),
    },
    estimates,
    minutesByTargetId,
  };
}

function detectSource(fileName: string, content: string): 'csv' | 'json' | 'html' | 'text' {
  const lower = fileName.toLowerCase();
  const trimmed = content.trimStart();

  if (lower.endsWith('.json') || trimmed.startsWith('{') || trimmed.startsWith('[')) {
    return 'json';
  }
  if (lower.endsWith('.html') || lower.endsWith('.htm') || /<a\s/i.test(content)) {
    return 'html';
  }
  if (lower.endsWith('.csv') || firstNonEmptyLine(content).includes(',')) {
    return 'csv';
  }

  return 'text';
}

function parseVisits(content: string, source: 'csv' | 'json' | 'html' | 'text'): BrowserHistoryVisit[] {
  switch (source) {
    case 'json':
      return parseJsonVisits(content);
    case 'csv':
      return parseCsvVisits(content);
    case 'html':
      return parseHtmlVisits(content);
    case 'text':
      return parseTextVisits(content);
  }
}

function parseJsonVisits(content: string): BrowserHistoryVisit[] {
  try {
    const parsed = JSON.parse(content) as unknown;
    const records = flattenJsonRecords(parsed);
    return records.flatMap((record) => visitFromRecord(record));
  } catch {
    return parseTextVisits(content);
  }
}

function flattenJsonRecords(value: unknown): Record<string, unknown>[] {
  if (Array.isArray(value)) {
    return value.flatMap((item) => flattenJsonRecords(item));
  }

  if (!isRecord(value)) {
    return [];
  }

  const directVisit = visitFromRecord(value);
  if (directVisit.length > 0) {
    return [value];
  }

  return Object.values(value).flatMap((item) => flattenJsonRecords(item));
}

function parseCsvVisits(content: string): BrowserHistoryVisit[] {
  const rows = parseCsv(content);
  if (rows.length === 0) {
    return [];
  }

  const [headerRow, ...dataRows] = rows;
  const headers = headerRow.map(normalizeHeader);
  const hasUrlHeader = headers.some((header) => ['url', 'uri', 'link', 'address'].includes(header));

  if (!hasUrlHeader) {
    return parseTextVisits(content);
  }

  return dataRows.flatMap((row) => {
    const record = headers.reduce<Record<string, unknown>>((accumulator, header, index) => {
      accumulator[header] = row[index];
      return accumulator;
    }, {});

    return visitFromRecord(record);
  });
}

function parseHtmlVisits(content: string): BrowserHistoryVisit[] {
  const visits: BrowserHistoryVisit[] = [];
  const linkRegex = /<a\b([^>]*)>(.*?)<\/a>/gis;
  let match: RegExpExecArray | null;

  while ((match = linkRegex.exec(content))) {
    const attributes = match[1];
    const href = attributeValue(attributes, 'href');
    if (!href || !isHttpUrl(href)) {
      continue;
    }

    const addDate = attributeValue(attributes, 'add_date') ?? attributeValue(attributes, 'last_visit') ?? attributeValue(attributes, 'last_modified');
    visits.push({
      url: decodeHtml(href),
      title: stripHtml(match[2]),
      visitedAt: parseDateValue(addDate),
    });
  }

  return visits.length > 0 ? visits : parseTextVisits(content);
}

function parseTextVisits(content: string): BrowserHistoryVisit[] {
  const matches = content.match(urlRegex) ?? [];
  return matches.map((url) => ({ url: cleanUrl(url) }));
}

function visitFromRecord(record: Record<string, unknown>): BrowserHistoryVisit[] {
  const normalized = normalizeRecord(record);
  const url = firstString(normalized, ['url', 'uri', 'link', 'address', 'pageurl']);
  if (!url || !isHttpUrl(url)) {
    return [];
  }

  return [
    {
      url: cleanUrl(url),
      title: firstString(normalized, ['title', 'name', 'pagetitle']),
      visitedAt: parseDateValue(firstValue(normalized, ['visitedat', 'visitdate', 'lastvisittime', 'lastvisited', 'timeusec', 'time_usec', 'timestamp', 'date', 'time'])),
      durationMs: parseDurationValue(firstValue(normalized, ['durationms', 'duration_ms', 'duration', 'durationseconds', 'duration_seconds', 'visitduration'])),
    },
  ];
}

function normalizeRecord(record: Record<string, unknown>): Record<string, unknown> {
  return Object.entries(record).reduce<Record<string, unknown>>((accumulator, [key, value]) => {
    accumulator[normalizeHeader(key)] = value;
    return accumulator;
  }, {});
}

function estimateHistoryMinutes(visits: BrowserHistoryVisit[], targets: TrackedTarget[]): BrowserHistoryTargetEstimate[] {
  const targetDomains = targets.map((target) => ({
    target,
    domains: (target.domains ?? []).map(normalizeDomain).filter(Boolean),
  }));
  const sortedVisits = [...visits].sort((a, b) => (a.visitedAt?.getTime() ?? 0) - (b.visitedAt?.getTime() ?? 0));
  const estimates = new Map<string, { milliseconds: number; visits: number; domains: Set<string> }>();

  sortedVisits.forEach((visit, index) => {
    const domain = domainFromUrl(visit.url);
    if (!domain) {
      return;
    }

    const target = targetDomains.find((candidate) => candidate.domains.some((targetDomain) => domainMatches(domain, targetDomain)))?.target;
    if (!target) {
      return;
    }

    const duration = visit.durationMs ?? inferVisitDuration(visit, sortedVisits[index + 1]);
    const current = estimates.get(target.id) ?? { milliseconds: 0, visits: 0, domains: new Set<string>() };
    current.milliseconds += duration;
    current.visits += 1;
    current.domains.add(domain);
    estimates.set(target.id, current);
  });

  return targets.map<BrowserHistoryTargetEstimate>((target) => {
    const estimate = estimates.get(target.id);
    return {
      targetId: target.id,
      minutes: estimate ? Math.round(estimate.milliseconds / 60000) : 0,
      visits: estimate?.visits ?? 0,
      domains: [...(estimate?.domains ?? [])].sort(),
    };
  });
}

function inferVisitDuration(visit: BrowserHistoryVisit, nextVisit?: BrowserHistoryVisit): number {
  if (!visit.visitedAt || !nextVisit?.visitedAt) {
    return DEFAULT_UNDATED_VISIT_MS;
  }

  const delta = nextVisit.visitedAt.getTime() - visit.visitedAt.getTime();
  if (delta <= 0) {
    return DEFAULT_UNDATED_VISIT_MS;
  }

  return Math.min(delta, MAX_INFERRED_VISIT_MS);
}

function visitsForDate(visits: BrowserHistoryVisit[], selectedDate: Date): BrowserHistoryVisit[] {
  const hasDatedVisits = visits.some((visit) => visit.visitedAt);
  if (!hasDatedVisits) {
    return visits;
  }

  const start = new Date(selectedDate);
  start.setHours(0, 0, 0, 0);
  const end = new Date(start);
  end.setDate(start.getDate() + 1);

  return visits.filter((visit) => {
    if (!visit.visitedAt) {
      return false;
    }

    const timestamp = visit.visitedAt.getTime();
    return timestamp >= start.getTime() && timestamp < end.getTime();
  });
}

function parseCsv(content: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let inQuotes = false;

  for (let index = 0; index < content.length; index += 1) {
    const char = content[index];
    const nextChar = content[index + 1];

    if (char === '"') {
      if (inQuotes && nextChar === '"') {
        field += '"';
        index += 1;
      } else {
        inQuotes = !inQuotes;
      }
      continue;
    }

    if (char === ',' && !inQuotes) {
      row.push(field);
      field = '';
      continue;
    }

    if ((char === '\n' || char === '\r') && !inQuotes) {
      if (char === '\r' && nextChar === '\n') {
        index += 1;
      }
      row.push(field);
      if (row.some((value) => value.trim().length > 0)) {
        rows.push(row);
      }
      row = [];
      field = '';
      continue;
    }

    field += char;
  }

  row.push(field);
  if (row.some((value) => value.trim().length > 0)) {
    rows.push(row);
  }

  return rows;
}

function parseDateValue(value: unknown): Date | undefined {
  if (value === undefined || value === null || value === '') {
    return undefined;
  }

  if (value instanceof Date && !Number.isNaN(value.getTime())) {
    return value;
  }

  if (typeof value === 'number') {
    return dateFromNumber(value);
  }

  const stringValue = String(value).trim();
  if (!stringValue) {
    return undefined;
  }

  const numericValue = Number(stringValue);
  if (Number.isFinite(numericValue)) {
    return dateFromNumber(numericValue);
  }

  const parsed = new Date(stringValue);
  return Number.isNaN(parsed.getTime()) ? undefined : parsed;
}

function dateFromNumber(value: number): Date | undefined {
  if (!Number.isFinite(value) || value <= 0) {
    return undefined;
  }

  let milliseconds: number;
  if (value > 10_000_000_000_000) {
    // Unix microseconds, or Chrome/WebKit microseconds since 1601 for SQLite exports.
    const unixMicroseconds = value / 1000;
    const webKitMicroseconds = (value - 11_644_473_600_000_000) / 1000;
    const oneYearFromNow = Date.now() + 366 * 24 * 60 * 60 * 1000;
    milliseconds = unixMicroseconds > oneYearFromNow && webKitMicroseconds > 0 ? webKitMicroseconds : unixMicroseconds;
  } else if (value > 10_000_000_000) {
    milliseconds = value;
  } else {
    milliseconds = value * 1000;
  }

  const date = new Date(milliseconds);
  return Number.isNaN(date.getTime()) ? undefined : date;
}

function parseDurationValue(value: unknown): number | undefined {
  if (value === undefined || value === null || value === '') {
    return undefined;
  }

  const numericValue = Number(String(value).trim());
  if (!Number.isFinite(numericValue) || numericValue <= 0) {
    return undefined;
  }

  const milliseconds = numericValue > 10_000 ? numericValue : numericValue * 1000;
  return Math.min(milliseconds, MAX_EXPLICIT_VISIT_MS);
}

function domainFromUrl(url: string): string | undefined {
  try {
    return normalizeDomain(new URL(url).hostname);
  } catch {
    return undefined;
  }
}

function domainMatches(domain: string, targetDomain: string): boolean {
  return domain === targetDomain || domain.endsWith(`.${targetDomain}`);
}

function normalizeDomain(domain: string): string {
  return domain.toLowerCase().replace(/^www\./, '').trim();
}

function normalizeHeader(header: string): string {
  return header.toLowerCase().replace(/[^a-z0-9]/g, '');
}

function firstValue(record: Record<string, unknown>, keys: string[]): unknown {
  return keys.map((key) => record[key]).find((value) => value !== undefined && value !== null && value !== '');
}

function firstString(record: Record<string, unknown>, keys: string[]): string | undefined {
  const value = firstValue(record, keys);
  return typeof value === 'string' && value.trim().length > 0 ? value.trim() : undefined;
}

function firstNonEmptyLine(content: string): string {
  return content.split(/\r?\n/).find((line) => line.trim().length > 0) ?? '';
}

function attributeValue(attributes: string, name: string): string | undefined {
  const regex = new RegExp(`${name}=["']([^"']+)["']`, 'i');
  return regex.exec(attributes)?.[1];
}

function stripHtml(value: string): string {
  return decodeHtml(value.replace(/<[^>]+>/g, '').trim());
}

function decodeHtml(value: string): string {
  return value
    .replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>');
}

function cleanUrl(url: string): string {
  return decodeHtml(url).replace(/[),.;]+$/g, '');
}

function isHttpUrl(url: string): boolean {
  return /^https?:\/\//i.test(url.trim());
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
