import { chromium } from 'playwright';
import fs from 'node:fs';
import path from 'node:path';

const BASE_URL = (process.env.BASE_URL || 'http://web:3000').replace(/\/$/, '');
const SCREENSHOT_DIR = process.env.SCREENSHOT_DIR || '';
if (SCREENSHOT_DIR) fs.mkdirSync(SCREENSHOT_DIR, { recursive: true });

const results = [];
let failed = 0;
function check(name, condition, detail = '') {
  results.push({ name, ok: Boolean(condition), detail });
  if (!condition) {
    failed += 1;
    console.log(`FAIL ${name}${detail ? ' | ' + detail : ''}`);
  } else {
    console.log(`PASS ${name}`);
  }
}

function parseMoney(text) {
  const match = String(text).trim().match(/^(-?)USD (\d+)\.(\d{2})$/);
  if (!match) throw new Error(`unparseable money: ${text}`);
  const cents = Number(match[2]) * 100 + Number(match[3]);
  return match[1] === '-' ? -cents : cents;
}

async function api(pathname, options = {}) {
  const response = await fetch(BASE_URL + pathname, {
    ...options,
    headers: { 'content-type': 'application/json', accept: 'application/json', ...(options.headers || {}) },
  });
  const body = await response.json().catch(() => null);
  return { status: response.status, body };
}

async function createHeldOrder(reference, version, sailingCode, route) {
  const payload = version === 0
    ? {
        schema_version: 0,
        passenger: { code: 'P-004', name: 'Rook Marlow' },
        sailing: { code: sailingCode, route },
        ticket: { legs: [
          { segment: `${sailingCode}-UI-01`, fare: '10.00', class: 'deck' },
          { segment: `${sailingCode}-UI-02`, fare: '10.50', class: 'cabin' },
        ] },
        discount: { type: 'islander', percent: 25 },
        total: '15.38',
        status: 'held',
      }
    : {
        schema_version: 1,
        passenger_code: 'P-005',
        passenger_name: 'Tamsin Reed',
        sailing_code: sailingCode,
        segments: [
          { code: `${sailingCode}-UI-01`, fare_cents: 1000, fare_class: 'deck' },
          { code: `${sailingCode}-UI-02`, fare_cents: 1050, fare_class: 'cabin' },
        ],
        discount: { kind: 'fare_club', percent: 25 },
        currency: 'USD',
        total_cents: 1538,
        status: 'held',
      };
  return api('/api/v1/bookings', {
    method: 'POST',
    body: JSON.stringify({ reference, schema_version: version, payload }),
  });
}

function newReference(prefix) {
  return `${prefix}-${Date.now().toString(36).toUpperCase()}`.slice(0, 39);
}

async function activateWithKeyboard(page, testId) {
  await page.evaluate(() => { if (document.activeElement && document.activeElement.blur) document.activeElement.blur(); });
  let found = false;
  for (let index = 0; index < 24; index += 1) {
    await page.keyboard.press('Tab');
    const active = await page.evaluate(() => document.activeElement ? document.activeElement.getAttribute('data-test') : null);
    if (active === testId) { found = true; break; }
  }
  if (!found) throw new Error(`keyboard could not focus ${testId}`);
  await Promise.all([page.waitForNavigation({ waitUntil: 'load' }), page.keyboard.press('Enter')]);
}

async function text(page, selector) {
  return (await page.locator(selector).first().innerText()).trim();
}

async function hookNumber(page, hook) {
  return Number(await text(page, `[data-test="${hook}"]`));
}

async function capture(page, filename) {
  if (!SCREENSHOT_DIR) return;
  await page.screenshot({ path: path.join(SCREENSHOT_DIR, filename), fullPage: true });
}

async function noHorizontalOverflow(page) {
  return page.evaluate(() => {
    const root = document.documentElement;
    const body = document.body;
    if (root.scrollWidth > window.innerWidth + 1) return false;
    if (body && body.scrollWidth > window.innerWidth + 1) return false;
    const header = document.querySelector('.site-header');
    if (header && header.getBoundingClientRect().right > window.innerWidth + 1) return false;
    const wrap = document.querySelector('main.wrap');
    return !wrap || wrap.getBoundingClientRect().right <= window.innerWidth + 1;
  });
}

async function formOperationId(page, buttonTestId) {
  const input = page.locator(`form:has([data-test="${buttonTestId}"]) input[name="operation_id"]`).first();
  if ((await input.count()) !== 1) throw new Error(`expected one operation_id input near ${buttonTestId}`);
  return (await input.inputValue()).trim();
}

async function flashText(page) {
  const flash = page.locator('[data-test="flash"]');
  if ((await flash.count()) !== 1) return '';
  return (await flash.first().innerText()).trim();
}

async function runScenario(browser, { label, width, height, sailingId, sailingCode, route, version, referencePrefix, screenshotPrefix }) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1 });
  const page = await context.newPage();
  const reference = newReference(referencePrefix);
  const manifestPath = `/staff/sailings/${sailingId}`;
  const settlementPath = `/staff/settlements/${sailingId}`;
  const overflow = [];
  const recordOverflow = async (stage) => {
    const ok = await noHorizontalOverflow(page);
    overflow.push({ stage, ok });
  };

  await page.goto(BASE_URL + manifestPath, { waitUntil: 'load' });
  await recordOverflow('manifest before');
  const seatsBefore = await hookNumber(page, 'seats-remaining');
  const heldBefore = await hookNumber(page, 'orders-held');
  const confirmedBefore = await hookNumber(page, 'orders-confirmed');
  await page.goto(BASE_URL + settlementPath, { waitUntil: 'load' });
  await recordOverflow('settlement before');
  const netBefore = parseMoney(await text(page, '[data-test="settlement-net"]'));
  const created = await createHeldOrder(reference, version, sailingCode, route);
  check(`${label}: API creates held order with floor total`, created.status === 201 && created.body?.reference === reference && created.body?.pricing?.total_cents === 1538, `status=${created.status} body=${JSON.stringify(created.body)}`);

  await page.goto(BASE_URL + manifestPath, { waitUntil: 'load' });
  await recordOverflow('manifest held');
  const seatsHeld = await hookNumber(page, 'seats-remaining');
  check(`${label}: held order consumes one seat`, seatsHeld === seatsBefore - 1, `before=${seatsBefore} held=${seatsHeld}`);
  check(`${label}: manifest counts synchronize after held create`, (await hookNumber(page, 'orders-held')) === heldBefore + 1 && (await hookNumber(page, 'orders-confirmed')) === confirmedBefore, `held=${await hookNumber(page, 'orders-held')} confirmed=${await hookNumber(page, 'orders-confirmed')}`);
  const heldManifestRow = page.locator('[data-test="sailing-booking-row"]').filter({ hasText: reference });
  check(`${label}: manifest shows the new held row`, (await heldManifestRow.count()) === 1 && (await heldManifestRow.first().innerText()).includes('held'), `rows=${await heldManifestRow.count()}`);

  await page.goto(BASE_URL + `/bookings/${reference}`, { waitUntil: 'load' });
  await recordOverflow('booking held');
  check(`${label}: booking page shows reference, held status and USD 15.38`, (await text(page, '[data-test="booking-reference"]')) === reference && (await text(page, '[data-test="booking-status"]')) === 'held' && (await text(page, '[data-test="booking-total"]')) === 'USD 15.38' && (await text(page, '[data-test="booking-refundable"]')) === 'USD 15.38', `status=${await text(page, '[data-test="booking-status"]')}`);
  check(`${label}: held booking offers only the confirm action`, (await page.locator('[data-test="confirm-button"]').count()) === 1 && (await page.locator('[data-test="cancel-button"]').count()) === 0, 'button visibility differs from state');
  const confirmOp = await formOperationId(page, 'confirm-button');
  check(`${label}: confirm form carries a non-empty operation_id`, confirmOp.length > 0 && confirmOp.length <= 120, `operation=${confirmOp}`);

  await activateWithKeyboard(page, 'confirm-button');
  const confirmedFlash = await flashText(page);
  check(`${label}: keyboard Enter confirms with flash and canonical state`, confirmedFlash.length > 0 && (await text(page, '[data-test="booking-status"]')) === 'confirmed' && (await text(page, '[data-test="booking-total"]')) === 'USD 15.38' && (await text(page, '[data-test="booking-refundable"]')) === 'USD 15.38', `flash=${confirmedFlash} status=${await text(page, '[data-test="booking-status"]')}`);
  await recordOverflow('booking confirmed');
  check(`${label}: confirmed booking offers only the cancel action`, (await page.locator('[data-test="confirm-button"]').count()) === 0 && (await page.locator('[data-test="cancel-button"]').count()) === 1, 'button visibility differs after confirm');
  let cancelOp = await formOperationId(page, 'cancel-button');
  check(`${label}: cancel form uses a fresh different operation_id`, cancelOp.length > 0 && cancelOp !== confirmOp, `confirm=${confirmOp} cancel=${cancelOp}`);
  await capture(page, `${screenshotPrefix}-confirmed.png`);

  await page.goto(BASE_URL + manifestPath, { waitUntil: 'load' });
  await recordOverflow('manifest confirmed');
  check(`${label}: confirm keeps seats consumed and moves held to confirmed`, (await hookNumber(page, 'seats-remaining')) === seatsHeld && (await hookNumber(page, 'orders-held')) === heldBefore && (await hookNumber(page, 'orders-confirmed')) === confirmedBefore + 1, `seats=${await hookNumber(page, 'seats-remaining')} held=${await hookNumber(page, 'orders-held')} confirmed=${await hookNumber(page, 'orders-confirmed')}`);
  const confirmedManifestRow = page.locator('[data-test="sailing-booking-row"]').filter({ hasText: reference });
  check(`${label}: manifest row synchronizes to confirmed`, (await confirmedManifestRow.count()) === 1 && (await confirmedManifestRow.first().innerText()).includes('confirmed'), `rows=${await confirmedManifestRow.count()}`);

  await page.goto(BASE_URL + settlementPath, { waitUntil: 'load' });
  await recordOverflow('settlement confirmed');
  const confirmedRow = page.locator(`tr[data-test="posting"][data-kind="confirm"][data-operation-id="${confirmOp}"]`);
  const netConfirmed = parseMoney(await text(page, '[data-test="settlement-net"]'));
  const confirmedKind = (await confirmedRow.count()) === 1 ? (await confirmedRow.first().locator('[data-test="posting-kind"]').innerText()).trim() : '';
  const confirmedAmount = (await confirmedRow.count()) === 1 ? (await confirmedRow.first().locator('[data-test="posting-amount"]').innerText()).trim() : '';
  check(`${label}: settlement confirm row exposes hooks, reference and +1538`, (await confirmedRow.count()) === 1 && confirmedKind === 'confirm' && parseMoney(confirmedAmount) === 1538 && (await confirmedRow.first().innerText()).includes(reference) && netConfirmed === netBefore + 1538, `rows=${await confirmedRow.count()} kind=${confirmedKind} amount=${confirmedAmount} net=${netConfirmed} before=${netBefore}`);
  await capture(page, `${screenshotPrefix}-settlement-confirmed.png`);

  await page.goto(BASE_URL + `/bookings/${reference}`, { waitUntil: 'load' });
  const freshCancelOp = await formOperationId(page, 'cancel-button');
  check(`${label}: rerendered cancel form gets a fresh operation_id`, freshCancelOp.length > 0 && freshCancelOp !== cancelOp && freshCancelOp !== confirmOp, `confirm=${confirmOp} earlierCancel=${cancelOp} freshCancel=${freshCancelOp}`);
  cancelOp = freshCancelOp;
  await activateWithKeyboard(page, 'cancel-button');
  const cancelledFlash = await flashText(page);
  check(`${label}: keyboard Enter cancels with flash, zero refundable and stable total`, cancelledFlash.length > 0 && (await text(page, '[data-test="booking-status"]')) === 'cancelled' && (await text(page, '[data-test="booking-total"]')) === 'USD 15.38' && (await text(page, '[data-test="booking-refundable"]')) === 'USD 0.00', `flash=${cancelledFlash} status=${await text(page, '[data-test="booking-status"]')}`);
  await recordOverflow('booking cancelled');
  check(`${label}: cancelled booking offers neither confirm nor cancel`, (await page.locator('[data-test="confirm-button"]').count()) === 0 && (await page.locator('[data-test="cancel-button"]').count()) === 0, 'action buttons remain on cancelled page');
  await capture(page, `${screenshotPrefix}-cancelled.png`);

  await page.goto(BASE_URL + manifestPath, { waitUntil: 'load' });
  await recordOverflow('manifest cancelled');
  check(`${label}: cancellation returns seat and restores manifest counts`, (await hookNumber(page, 'seats-remaining')) === seatsBefore && (await hookNumber(page, 'orders-held')) === heldBefore && (await hookNumber(page, 'orders-confirmed')) === confirmedBefore, `seats=${await hookNumber(page, 'seats-remaining')} expected=${seatsBefore}`);
  const manifestRow = page.locator('[data-test="sailing-booking-row"]').filter({ hasText: reference });
  check(`${label}: manifest row synchronizes to cancelled`, (await manifestRow.count()) === 1 && (await manifestRow.first().innerText()).includes('cancelled'), `rows=${await manifestRow.count()}`);

  await page.goto(BASE_URL + settlementPath, { waitUntil: 'load' });
  await recordOverflow('settlement cancelled');
  const confirmRowAfter = page.locator(`tr[data-test="posting"][data-kind="confirm"][data-operation-id="${confirmOp}"]`);
  const cancelRow = page.locator(`tr[data-test="posting"][data-kind="cancel"][data-operation-id="${cancelOp}"]`);
  const cancelKind = (await cancelRow.count()) === 1 ? (await cancelRow.first().locator('[data-test="posting-kind"]').innerText()).trim() : '';
  const cancelAmount = (await cancelRow.count()) === 1 ? (await cancelRow.first().locator('[data-test="posting-amount"]').innerText()).trim() : '';
  const netCancelled = parseMoney(await text(page, '[data-test="settlement-net"]'));
  check(`${label}: settlement keeps confirm and adds hooked cancel reversal`, (await confirmRowAfter.count()) === 1 && (await cancelRow.count()) === 1 && cancelKind === 'cancel' && parseMoney(cancelAmount) === -1538 && (await cancelRow.first().innerText()).includes(reference) && netCancelled === netBefore, `confirm=${await confirmRowAfter.count()} cancel=${await cancelRow.count()} kind=${cancelKind} amount=${cancelAmount} net=${netCancelled} before=${netBefore}`);
  await capture(page, `${screenshotPrefix}-settlement-cancelled.png`);

  const failedOverflow = overflow.filter((entry) => !entry.ok).map((entry) => entry.stage);
  check(`${label}: booking, manifest and settlement pages have no horizontal overflow at ${width}x${height}`, failedOverflow.length === 0, `overflow stages=${failedOverflow.join(', ')}`);
  await context.close();
}

const launchOptions = { headless: true };
if (process.env.PW_CHANNEL) launchOptions.channel = process.env.PW_CHANNEL;
const browser = await chromium.launch(launchOptions);
try {
  await runScenario(browser, { label: 'desktop-1280', width: 1280, height: 800, sailingId: 3, sailingCode: 'HW-201', route: 'Copper Dock to North Beacon', version: 0, referencePrefix: 'HW-UI-A', screenshotPrefix: 'ui-1280' });
  await runScenario(browser, { label: 'mobile-390', width: 390, height: 844, sailingId: 4, sailingCode: 'HW-202', route: 'Willow Pier to Glass Harbor', version: 1, referencePrefix: 'HW-UI-B', screenshotPrefix: 'ui-390' });
} catch (error) {
  failed += 1;
  console.log(`FAIL scenario exception | ${error.stack || error.message}`);
} finally {
  await browser.close();
}
console.log(`UI_SUMMARY passed=${results.filter((row) => row.ok).length} failed=${failed}`);
console.log('UI_RESULT_JSON: ' + JSON.stringify({ ok: failed === 0, passed: results.filter((row) => row.ok).length, failed, results }));
process.exit(failed === 0 ? 0 : 1);
