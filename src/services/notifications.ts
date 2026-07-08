import { Platform } from 'react-native';
import * as Notifications from 'expo-notifications';
import { formatCurrency, formatDuration } from '../domain/cost';
import type { CurrencyCode } from '../types';

Notifications.setNotificationHandler({
  handleNotification: async () => ({
    shouldShowAlert: true,
    shouldShowBanner: true,
    shouldShowList: true,
    shouldPlaySound: true,
    shouldSetBadge: false,
  }),
});

type DigestInput = {
  cost: number;
  currency: CurrencyCode;
  minutes: number;
  hour: number;
  minute: number;
};

export async function ensureNotificationPermissions(): Promise<boolean> {
  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync('daily-digest', {
      name: 'Daily ScrollCost Digest',
      importance: Notifications.AndroidImportance.DEFAULT,
    });
  }

  const existing = await Notifications.getPermissionsAsync();
  if (existing.granted || existing.ios?.status === Notifications.IosAuthorizationStatus.PROVISIONAL) {
    return true;
  }

  const requested = await Notifications.requestPermissionsAsync();
  return requested.granted || requested.ios?.status === Notifications.IosAuthorizationStatus.PROVISIONAL;
}

export async function scheduleDailyDigest({ cost, currency, minutes, hour, minute }: DigestInput): Promise<string | null> {
  const granted = await ensureNotificationPermissions();
  if (!granted) {
    return null;
  }

  await Notifications.cancelAllScheduledNotificationsAsync();

  return Notifications.scheduleNotificationAsync({
    content: {
      title: 'Today’s scroll cost is ready',
      body: `${formatDuration(minutes)} of tracked scrolling cost ${formatCurrency(cost, currency)} today`,
      data: { kind: 'daily-scrollcost-digest' },
    },
    trigger: {
      hour,
      minute,
      repeats: true,
      channelId: 'daily-digest',
    } as any,
  });
}

export async function sendTestDigest(cost: number, currency: CurrencyCode, minutes: number): Promise<boolean> {
  const granted = await ensureNotificationPermissions();
  if (!granted) {
    return false;
  }

  await Notifications.scheduleNotificationAsync({
    content: {
      title: 'ScrollCost preview',
      body: `${formatDuration(minutes)} scrolling = ${formatCurrency(cost, currency)}. Here’s what you traded it for`,
      data: { kind: 'test-scrollcost-digest' },
    },
    trigger: null,
  });

  return true;
}
