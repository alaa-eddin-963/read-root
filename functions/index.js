'use strict';

// Push notifications for friends' nudges and cheers.
//
// The app writes nudges/{from_to} (see firestore.rules, which already make
// sure the two are accepted friends and enforce the 6-hour cooldown). This
// function sees the write and notifies every device registered under
// profiles/{to}/devices, in the language each device registered with.
// Android shows the notification when the app is in the background or
// closed; while the app is open it shows its own in-app message.

const {onDocumentWritten} = require('firebase-functions/v2/firestore');
const {logger} = require('firebase-functions');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore} = require('firebase-admin/firestore');
const {getMessaging} = require('firebase-admin/messaging');

const {nudgeText, isNewSending, isDeadToken} = require('./nudge_message');

initializeApp();

/** Devices notified per reader (most recently seen first). */
const MAX_DEVICES = 10;

exports.pushNudge = onDocumentWritten('nudges/{id}', async (event) => {
  const change = event.data;
  if (!change) return;
  const before = change.before.exists ? change.before.data() : null;
  const after = change.after.exists ? change.after.data() : null;
  if (!isNewSending(before, after)) return;

  const db = getFirestore();
  const profile = await db.doc(`profiles/${after.to}`).get();
  // No friends profile, or notifications turned off for the account.
  if (!profile.exists || profile.get('notify') === false) return;

  const devices = await profile.ref
    .collection('devices')
    .orderBy('updatedAt', 'desc')
    .limit(MAX_DEVICES)
    .get();
  const targets = devices.docs.filter(
    (d) => typeof d.get('token') === 'string',
  );
  if (targets.length === 0) return;

  const id = event.params.id;
  const messages = targets.map((d) => {
    const {title, body} = nudgeText(after.kind, after.fromName, d.get('lang'));
    return {
      token: d.get('token'),
      notification: {title, body},
      data: {type: 'nudge', nudge: id},
      android: {
        priority: 'high',
        // A newer nudge from the same friend replaces the older one.
        collapseKey: id,
        notification: {channelId: 'nudges', tag: id, icon: 'ic_notification'},
      },
    };
  });

  const result = await getMessaging().sendEach(messages);
  const dead = [];
  result.responses.forEach((r, i) => {
    if (r.success) return;
    if (isDeadToken(r.error)) {
      dead.push(targets[i].ref.delete());
    } else {
      logger.warn('Nudge push failed', {nudge: id, code: r.error?.code});
    }
  });
  await Promise.all(dead);
  logger.info('Nudge pushed', {
    nudge: id,
    sent: result.successCount,
    removed: dead.length,
  });
});
