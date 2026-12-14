'use strict';

// What a nudge notification says, and when one is sent. Pure functions,
// tested in nudge_message.test.js. The wording matches nudgeMessage() in
// lib/features/friends/presentation/friends_screen.dart.

/** Builds the title and body for one nudge in 'ar' or 'en'. */
function nudgeText(kind, fromName, lang) {
  const ar = lang === 'ar';
  const name =
    typeof fromName === 'string' && fromName.trim()
      ? fromName.trim()
      : ar ? 'صديقك' : 'Your friend';
  if (kind === 'cheer') {
    return ar
      ? {title: 'أحسنت!', body: `${name} يشجّعك على قراءتك اليوم.`}
      : {title: 'Well done!', body: `${name} cheered your reading today.`};
  }
  return ar
    ? {title: 'حان وقت القراءة', body: `${name} يذكّرك بقراءة اليوم.`}
    : {title: 'Time to read', body: `${name} is reminding you to read today.`};
}

function sameTime(a, b) {
  if (!a || !b) return a === b;
  return typeof a.isEqual === 'function'
    ? a.isEqual(b)
    : a.valueOf() === b.valueOf();
}

/**
 * A write to nudges/{from_to} is a new sending when the document is new or
 * its sentAt changed (the same document is reused for each nudge). The
 * recipient marking it seen is not.
 */
function isNewSending(before, after) {
  if (!after || after.seen !== false || !after.sentAt) return false;
  if (!before) return true;
  return !sameTime(before.sentAt, after.sentAt);
}

/** FCM errors that mean the token will never work again. */
const DEAD_TOKEN_ERRORS = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

function isDeadToken(error) {
  return !!error && DEAD_TOKEN_ERRORS.has(error.code);
}

module.exports = {nudgeText, isNewSending, isDeadToken};
