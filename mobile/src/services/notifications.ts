import { Platform } from 'react-native';
import * as Notifications from 'expo-notifications';
import { formatDuration } from '../domain/time';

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
  minutes: number;
  hour: number;
  minute: number;
};

export async function ensureNotificationPermissions(): Promise<boolean> {
  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync('daily-digest', {
      name: 'Daily time.md Digest',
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

export async function cancelScheduledDigests(): Promise<void> {
  await Notifications.cancelAllScheduledNotificationsAsync();
}

export async function scheduleDailyDigest({ minutes, hour, minute }: DigestInput): Promise<string | null> {
  const granted = await ensureNotificationPermissions();
  if (!granted) {
    return null;
  }

  await cancelScheduledDigests();

  return Notifications.scheduleNotificationAsync({
    content: {
      title: 'Today’s screen time',
      body: `You logged ${formatDuration(minutes)} of included screen time today.`,
      data: { kind: 'daily-timemd-digest' },
    },
    trigger: {
      hour,
      minute,
      repeats: true,
      channelId: 'daily-digest',
    } as any,
  });
}

export async function sendTestDigest(minutes: number): Promise<boolean> {
  const granted = await ensureNotificationPermissions();
  if (!granted) {
    return false;
  }

  await Notifications.scheduleNotificationAsync({
    content: {
      title: 'time.md preview',
      body: `You’ve logged ${formatDuration(minutes)} of included screen time so far today.`,
      data: { kind: 'test-timemd-digest' },
    },
    trigger: null,
  });

  return true;
}
