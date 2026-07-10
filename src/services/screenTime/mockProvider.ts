import type { ScreenTimeAuthorization, ScreenTimeDetailedUsage, ScreenTimeProvider, ScreenTimeUsage } from './types';

function seededOffset(id: string, day: number): number {
  const seed = id.split('').reduce((sum, char) => sum + char.charCodeAt(0), 0) + day * 17;
  return (seed % 21) - 10;
}

const demoUsage: Array<Omit<ScreenTimeUsage, 'minutes'> & { baseMinutes: number }> = [
  {
    targetId: 'app:ios:com.apple.mobilesafari',
    type: 'app',
    identifier: 'com.apple.mobilesafari',
    name: 'Safari',
    displayName: 'Safari',
    category: 'Information & Reading',
    source: 'mock',
    baseMinutes: 64,
  },
  {
    targetId: 'app:ios:com.apple.MobileSMS',
    type: 'app',
    identifier: 'com.apple.MobileSMS',
    name: 'Messages',
    displayName: 'Messages',
    category: 'Social',
    source: 'mock',
    baseMinutes: 31,
  },
  {
    targetId: 'app:ios:com.apple.mobilenotes',
    type: 'app',
    identifier: 'com.apple.mobilenotes',
    name: 'Notes',
    displayName: 'Notes',
    category: 'Productivity',
    source: 'mock',
    baseMinutes: 42,
  },
  {
    targetId: 'web:news.ycombinator.com',
    type: 'website',
    identifier: 'news.ycombinator.com',
    name: 'news.ycombinator.com',
    displayName: 'news.ycombinator.com',
    category: 'Information & Reading',
    source: 'mock',
    baseMinutes: 18,
  },
];

export const mockScreenTimeProvider: ScreenTimeProvider = {
  kind: 'mock',

  async getAuthorizationStatus(): Promise<ScreenTimeAuthorization> {
    return 'authorized';
  },

  async requestAuthorization(): Promise<ScreenTimeAuthorization> {
    return 'authorized';
  },

  async getDailyUsage(date: Date): Promise<ScreenTimeUsage[]> {
    const day = date.getDate();

    return demoUsage.map(({ baseMinutes, ...item }) => ({
      ...item,
      minutes: Math.max(0, baseMinutes + seededOffset(item.targetId, day)),
      sourceMinutes: item.type === 'website'
        ? { web: Math.max(0, baseMinutes + seededOffset(item.targetId, day)) }
        : { mobile: Math.max(0, baseMinutes + seededOffset(item.targetId, day)) },
    }));
  },

  async getDetailedUsage(date: Date): Promise<ScreenTimeDetailedUsage[]> {
    const day = date.getDate();
    const start = new Date(date);
    start.setHours(9, 0, 0, 0);

    return demoUsage.map((item, index) => {
      const minutes = Math.max(0, item.baseMinutes + seededOffset(item.targetId, day));
      const startMs = start.getTime() + index * 90 * 60 * 1000;
      return {
        kind: item.type === 'website' ? 'webDomain' : 'application',
        identifier: item.identifier,
        displayName: item.displayName,
        category: item.category,
        deviceName: 'Demo iPhone',
        deviceModel: 'iPhone',
        startMs,
        endMs: startMs + minutes * 60 * 1000,
        durationMs: minutes * 60 * 1000,
        minutes,
        pickups: item.type === 'app' ? Math.max(1, Math.round(minutes / 8)) : undefined,
        notifications: item.type === 'app' ? Math.max(0, Math.round(minutes / 15)) : undefined,
      };
    });
  },
};
