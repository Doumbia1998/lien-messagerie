import { test } from 'node:test';
import assert from 'node:assert/strict';
import { redactUrl } from '../src/app.ts';

test('les jetons ne sont jamais écrits dans les journaux', () => {
  assert.equal(redactUrl('/api/ws?token=abc123'), '/api/ws?token=***');
  assert.equal(redactUrl('/api/x?a=1&token=abc&b=2'), '/api/x?a=1&token=***&b=2');
  assert.equal(redactUrl('/api/blobs/42'), '/api/blobs/42');
  assert.equal(redactUrl(undefined), undefined);
});
