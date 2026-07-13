export function sumMinutes(items: Array<{ minutes: number; enabled?: boolean }>): number {
  return items.reduce((total, item) => total + (item.enabled === false ? 0 : item.minutes), 0);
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
