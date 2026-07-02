#!/usr/bin/env node
import { randomInt } from 'node:crypto';
import { writeFile } from 'node:fs/promises';
import process from 'node:process';

const STRIPE_API_BASE = 'https://api.stripe.com/v1';
const STRIPE_API_VERSION = '2026-05-27.dahlia';
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function parseArgs(argv) {
  const args = {};
  for (const arg of argv) {
    if (!arg.startsWith('--')) continue;
    const [key, rawValue] = arg.slice(2).split('=');
    args[key] = rawValue ?? 'true';
  }
  return args;
}

function env(name, fallback = '') {
  return process.env[name] || fallback;
}

function todayCompact() {
  return new Date().toISOString().slice(0, 10).replaceAll('-', '');
}

function timestampForFile() {
  return new Date().toISOString().replace(/[:.]/g, '-');
}

function parsePositiveInt(value, fallback) {
  const parsed = Number.parseInt(value, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

function parseExpiresAt(value) {
  if (!value) return '';
  if (/^\d+$/.test(value)) return value;
  const timestamp = Date.parse(value);
  if (!Number.isFinite(timestamp)) {
    throw new Error(`PROMO_EXPIRES_AT must be a Unix timestamp or ISO date, got: ${value}`);
  }
  return String(Math.floor(timestamp / 1000));
}

function makeCode(prefix, randomLength = 8) {
  let suffix = '';
  for (let i = 0; i < randomLength; i += 1) {
    suffix += CODE_ALPHABET[randomInt(0, CODE_ALPHABET.length)];
  }
  return `${prefix}-${suffix}`.toUpperCase();
}

function toFormBody(params = {}) {
  const body = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value === undefined || value === null || value === '') continue;
    body.append(key, String(value));
  }
  return body;
}

async function stripeRequest(apiKey, method, path, params = {}, { idempotencyKey = '' } = {}) {
  const upperMethod = method.toUpperCase();
  let url = `${STRIPE_API_BASE}${path}`;
  const headers = {
    authorization: `Bearer ${apiKey}`,
    'Stripe-Version': STRIPE_API_VERSION,
  };
  const init = { method: upperMethod, headers };
  const formBody = toFormBody(params);

  if (upperMethod === 'GET') {
    const query = formBody.toString();
    if (query) url = `${url}?${query}`;
  } else {
    headers['content-type'] = 'application/x-www-form-urlencoded';
    if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey;
    init.body = formBody.toString();
  }

  const response = await fetch(url, init);
  const text = await response.text();
  const payload = text ? JSON.parse(text) : {};

  if (!response.ok) {
    const error = new Error(payload?.error?.message || `Stripe returned HTTP ${response.status}.`);
    error.status = response.status;
    error.stripe = payload?.error;
    throw error;
  }

  return payload;
}

async function getProductIdForPrice(apiKey, priceId) {
  if (!priceId) return '';
  const price = await stripeRequest(apiKey, 'GET', `/prices/${encodeURIComponent(priceId)}`);
  return typeof price.product === 'string' ? price.product : '';
}

async function getOrCreateCoupon(apiKey, options) {
  try {
    const existing = await stripeRequest(apiKey, 'GET', `/coupons/${encodeURIComponent(options.couponId)}`);
    console.log(`Using existing coupon: ${existing.id}`);
    return existing;
  } catch (error) {
    if (error.status !== 404) throw error;
  }

  const params = {
    id: options.couponId,
    name: options.couponName,
    percent_off: 100,
    duration: 'once',
    max_redemptions: options.count,
    'metadata[app]': 'time.md',
    'metadata[campaign]': options.campaign,
    'metadata[purpose]': 'discord-beta-launch',
  };

  if (options.productId) {
    params['applies_to[products][0]'] = options.productId;
  }

  const coupon = await stripeRequest(apiKey, 'POST', '/coupons', params, {
    idempotencyKey: `coupon-${options.couponId}`,
  });
  console.log(`Created coupon: ${coupon.id}`);
  return coupon;
}

async function createPromotionCode(apiKey, options) {
  const params = {
    'promotion[type]': 'coupon',
    'promotion[coupon]': options.couponId,
    code: options.code,
    active: true,
    max_redemptions: options.maxRedemptions,
    expires_at: options.expiresAt,
    'metadata[app]': 'time.md',
    'metadata[campaign]': options.campaign,
    'metadata[purpose]': 'discord-beta-launch',
  };

  return stripeRequest(apiKey, 'POST', '/promotion_codes', params, {
    idempotencyKey: `promotion-code-${options.code}`,
  });
}

function csvEscape(value) {
  const stringValue = String(value ?? '');
  if (!/[",\n]/.test(stringValue)) return stringValue;
  return `"${stringValue.replaceAll('"', '""')}"`;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const dryRun = args['dry-run'] === 'true' || env('DRY_RUN') === '1';
  const apiKey = env('STRIPE_API_KEY', env('STRIPE_SECRET_KEY'));
  const count = parsePositiveInt(args.count || env('PROMO_CODE_COUNT'), 50);
  const codePrefix = (args.prefix || env('PROMO_CODE_PREFIX', 'TIMEMD-BETA')).toUpperCase();
  const individualCodes = args.individual === 'true' || env('PROMO_INDIVIDUAL_CODES') === '1';
  const sharedCode = (args.code || env('PROMO_CODE', `${codePrefix}-${todayCompact()}`)).toUpperCase();
  const campaign = args.campaign || env('PROMO_CAMPAIGN', `discord-beta-${todayCompact()}`);
  const couponId = args.coupon || env('PROMO_COUPON_ID', `timemd_beta_${todayCompact()}`);
  const couponName = args.name || env('PROMO_COUPON_NAME', 'time.md Discord beta launch - 100% off');
  const maxRedemptionsInput = args['max-redemptions'] || env('PROMO_CODE_MAX_REDEMPTIONS');
  const maxRedemptions = maxRedemptionsInput ? parsePositiveInt(maxRedemptionsInput, count) : individualCodes ? 1 : count;
  const totalMaxRedemptions = individualCodes ? count * maxRedemptions : maxRedemptions;
  const expiresAt = parseExpiresAt(args['expires-at'] || env('PROMO_EXPIRES_AT'));
  const explicitProductId = args.product || env('STRIPE_PRODUCT_ID');
  const priceId = args.price || env('STRIPE_PRICE_ID');
  const outputPath = args.output || env('PROMO_OUTPUT', `stripe-beta-promotion-codes-${timestampForFile()}.csv`);

  if (!dryRun && !apiKey) {
    throw new Error('Set STRIPE_API_KEY or STRIPE_SECRET_KEY. Prefer a restricted Stripe API key with coupon/promotion-code write access.');
  }

  console.log(
    individualCodes
      ? `${dryRun ? 'Dry run: would create' : 'Creating'} ${count} single-use Stripe promotion codes.`
      : `${dryRun ? 'Dry run: would create' : 'Creating'} one shared Stripe promotion code (${sharedCode}) with ${maxRedemptions} redemptions.`,
  );
  console.log(`Campaign: ${campaign}`);
  console.log(`Coupon: ${couponId}`);

  let productId = explicitProductId;
  if (!dryRun && !productId && priceId) {
    productId = await getProductIdForPrice(apiKey, priceId);
  }
  if (productId) console.log(`Restricting coupon to product: ${productId}`);

  if (!dryRun) {
    await getOrCreateCoupon(apiKey, { couponId, couponName, count: totalMaxRedemptions, campaign, productId });
  }

  const rows = [];
  const seenCodes = new Set();
  const promotionCodeCount = individualCodes ? count : 1;
  for (let index = 0; index < promotionCodeCount; index += 1) {
    let promotionCode;
    for (let attempt = 1; attempt <= 5; attempt += 1) {
      const code = individualCodes ? makeCode(codePrefix) : sharedCode;
      if (seenCodes.has(code)) continue;
      seenCodes.add(code);

      try {
        if (dryRun) {
          promotionCode = {
            id: `dry_run_${index + 1}`,
            code,
            coupon: { id: couponId },
            active: true,
            max_redemptions: maxRedemptions,
            expires_at: expiresAt || '',
          };
        } else {
          promotionCode = await createPromotionCode(apiKey, {
            couponId,
            code,
            maxRedemptions,
            expiresAt,
            campaign,
          });
        }
        break;
      } catch (error) {
        const isDuplicate = error.stripe?.code === 'resource_already_exists' || /already exists/i.test(error.message);
        if (!individualCodes || !isDuplicate || attempt === 5) throw error;
      }
    }

    rows.push({
      code: promotionCode.code,
      promotion_code_id: promotionCode.id,
      coupon_id:
        typeof promotionCode.coupon === 'string'
          ? promotionCode.coupon
          : promotionCode.coupon?.id || promotionCode.promotion?.coupon || couponId,
      max_redemptions: promotionCode.max_redemptions || maxRedemptions,
      expires_at: promotionCode.expires_at || '',
      active: promotionCode.active,
    });
    console.log(`${String(index + 1).padStart(String(promotionCodeCount).length, '0')}/${promotionCodeCount} ${promotionCode.code}`);
  }

  const header = ['code', 'promotion_code_id', 'coupon_id', 'max_redemptions', 'expires_at', 'active'];
  const csv = [header.join(','), ...rows.map((row) => header.map((key) => csvEscape(row[key])).join(','))].join('\n');
  await writeFile(outputPath, `${csv}\n`, 'utf8');
  console.log(`Wrote ${rows.length} codes to ${outputPath}`);
}

main().catch((error) => {
  console.error(error.message || error);
  process.exit(1);
});
