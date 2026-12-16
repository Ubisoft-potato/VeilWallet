'use strict';

// No network or running fork required.
const { readBatch, readFailure } = require('./local-forks.cjs');
const read = { method: 'eth_call' };
const write = { method: 'eth_sendRawTransaction' };

async function check(batch, failure, expectedCalls, recover = false, disconnected = false) {
  let calls = 0;
  let success = false;
  try {
    success = await readBatch(1, batch, async () => {
      calls++;
      if (recover && calls === 2) return true;
      throw failure;
    }, () => disconnected);
  } catch (error) {
    if (expectedCalls === 0 && readFailure(error) !== failure) throw error;
    if (expectedCalls > 0 && error !== failure) throw error;
  }
  if (calls !== expectedCalls || success !== recover) throw new Error('Unexpected read retry behavior');
}

async function run() {
  const reset = { code: 'ECONNRESET' };
  await check([read], reset, 2, true);
  await check([read], { code: 'EPIPE' }, 2);
  await check([read], reset, 1, false, true);
  for (const batch of [[], Array(101).fill(read)]) {
    await check(batch, 'Invalid fork batch size', 0);
  }
  for (const batch of [[write], [read, write], [{ method: 'eth_sendTransaction' }]]) {
    await check(batch, 'Public RPC writes are prohibited', 0);
  }
  for (const batch of [[null], [read, { method: 'unknown' }]]) {
    await check(batch, 'RPC method outside read allowlist', 0);
  }
  for (const status of [403, 429, 503]) {
    const error = new Error('RPC HTTP status ' + status);
    await check([read], error, 1);
    if (readFailure(error) !== error.message) throw new Error('Missing status');
  }
  if (readFailure(new Error('untrusted response')) !== 'Fork gateway read failed') {
    throw new Error('Unexpected diagnostic disclosure');
  }
  console.log('Fork read checks passed');
}

run().catch(() => { console.error('Fork read checks failed'); process.exitCode = 1; });
