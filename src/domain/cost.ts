import type { CurrencyCode, UsagePoint } from '../types';

export const currencySymbols: Record<CurrencyCode, string> = {
  INR: '₹',
  USD: '$',
  EUR: '€',
  GBP: '£',
};

export function calculateCost(minutes: number, hourlyValue: number): number {
  return (minutes / 60) * hourlyValue;
}

export function sumMinutes(items: Array<{ minutes: number; enabled?: boolean }>): number {
  return items.reduce((total, item) => total + (item.enabled === false ? 0 : item.minutes), 0);
}

export function formatCurrency(value: number, currency: CurrencyCode): string {
  const symbol = currencySymbols[currency];
  const rounded = Math.round(value);
  return `${symbol}${rounded.toLocaleString()}`;
}

export function formatDuration(totalMinutes: number): string {
  const roundedMinutes = Math.max(0, Math.round(totalMinutes));
  const hours = Math.floor(roundedMinutes / 60);
  const minutes = roundedMinutes % 60;

  if (hours === 0) {
    return roundedMinutes === 0 && totalMinutes > 0 ? '<1m' : `${minutes}m`;
  }

  if (minutes === 0) {
    return `${hours}h`;
  }

  return `${hours}h ${minutes}m`;
}

export function dailyProjection(currentMinutes: number, currentHour = new Date().getHours()): number {
  const elapsedHours = Math.max(currentHour + 1, 1);
  return Math.round((currentMinutes / elapsedHours) * 24);
}

export function buildWeeklySeries(todayMinutes: number): UsagePoint[] {
  const labels = ['Thu', 'Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Today'];
  const multipliers = [0.72, 0.88, 1.24, 1.1, 0.94, 0.81, 1];

  return labels.map((label, index) => ({
    label,
    minutes: Math.max(18, Math.round(todayMinutes * multipliers[index])),
  }));
}
