import { mockScreenTimeProvider } from './mockProvider';
import { createNativeScreenTimeProvider } from './nativeProvider';
import type { ScreenTimeProvider } from './types';

export type { ScreenTimeAuthorization, ScreenTimeProvider, ScreenTimeUsage } from './types';

export function getScreenTimeProvider(): ScreenTimeProvider {
  return createNativeScreenTimeProvider() ?? mockScreenTimeProvider;
}
