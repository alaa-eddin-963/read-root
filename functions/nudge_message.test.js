'use strict';

// Run with: npm test (node --test)
const test = require('node:test');
const assert = require('node:assert/strict');
const {nudgeText, isNewSending, isDeadToken} = require('./nudge_message');

const t = (ms) => ({
  ms,
  isEqual(o) {
    return o.ms === ms;
  },
});

test('wording follows the kind and the language', () => {
  assert.deepEqual(nudgeText('nudge', 'Omar', 'en'), {
    title: 'Time to read',
    body: 'Omar is reminding you to read today.',
  });
  assert.equal(
    nudgeText('cheer', 'Omar', 'en').body,
    'Omar cheered your reading today.',
  );
  assert.equal(nudgeText('cheer', 'عمر', 'ar').title, 'أحسنت!');
  assert.equal(nudgeText('nudge', '', 'ar').body, 'صديقك يذكّرك بقراءة اليوم.');
  assert.equal(nudgeText('nudge', undefined, 'xx').body.startsWith('Your friend'), true);
});

test('only a new sending notifies', () => {
  const sent = {seen: false, sentAt: t(1)};
  assert.equal(isNewSending(null, sent), true); // first nudge
  assert.equal(isNewSending({seen: true, sentAt: t(1)}, {seen: false, sentAt: t(2)}), true); // again
  assert.equal(isNewSending(sent, {seen: true, sentAt: t(1)}), false); // marked seen
  assert.equal(isNewSending(sent, sent), false); // unchanged
  assert.equal(isNewSending(sent, null), false); // deleted
  assert.equal(isNewSending(null, {seen: false, sentAt: null}), false); // no time yet
});

test('dead tokens are recognised', () => {
  assert.equal(isDeadToken({code: 'messaging/registration-token-not-registered'}), true);
  assert.equal(isDeadToken({code: 'messaging/internal-error'}), false);
  assert.equal(isDeadToken(undefined), false);
});
