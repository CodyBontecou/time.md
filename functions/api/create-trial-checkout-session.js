import { jsonError } from '../../cloudflare/lib/http.js';
import { salesEnded } from '../../cloudflare/lib/sales.js';

export async function onRequestPost() {
  return salesEnded();
}

export async function onRequestGet() {
  return jsonError('Method not allowed', 405);
}
