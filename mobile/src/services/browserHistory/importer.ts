import * as DocumentPicker from 'expo-document-picker';
import * as FileSystem from 'expo-file-system';
import { parseBrowserHistory } from './parser';
import type { BrowserHistoryImportResult } from './types';

export type BrowserHistoryPickerResult =
  | { canceled: true }
  | { canceled: false; result: BrowserHistoryImportResult };

export async function importBrowserHistoryFile(selectedDate: Date): Promise<BrowserHistoryPickerResult> {
  const picked = await DocumentPicker.getDocumentAsync({
    type: [
      'text/*',
      'application/json',
      'application/csv',
      'text/csv',
      'text/html',
      'application/octet-stream',
    ],
    copyToCacheDirectory: true,
    multiple: false,
  });

  if (picked.canceled) {
    return { canceled: true };
  }

  const asset = picked.assets[0];
  if (!asset) {
    return { canceled: true };
  }

  let content: string;
  try {
    content = await FileSystem.readAsStringAsync(asset.uri, {
      encoding: FileSystem.EncodingType.UTF8,
    });
  } finally {
    await FileSystem.deleteAsync(asset.uri, { idempotent: true }).catch(() => undefined);
  }

  return {
    canceled: false,
    result: parseBrowserHistory({
      content,
      fileName: asset.name ?? 'browser-history',
      selectedDate,
    }),
  };
}
