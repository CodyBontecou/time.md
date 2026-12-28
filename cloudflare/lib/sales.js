import { jsonError } from './http.js';

// time.md is no longer sold. Installed apps show this text when someone starts a trial, so keep it readable there.
export const SALES_ENDED_MESSAGE =
  'time.md is no longer sold and new trials have ended. Existing licenses and trials keep working.';

export function salesEnded() {
  return jsonError(SALES_ENDED_MESSAGE, 410);
}
