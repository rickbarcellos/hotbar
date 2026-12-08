const API = 'https://api.resend.com';

export type Email = { from: string; to: string[]; subject: string; text: string; html?: string; replyTo?: string; idempotencyKey?: string };

async function call(key: string, method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
  return fetch(`${API}${path}`, {
    method,
    headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json', ...headers },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

const contact = (email: string) => `/contacts/${encodeURIComponent(email)}`;

export async function sendEmail(key: string, email: Email): Promise<void> {
  const res = await call(
    key,
    'POST',
    '/emails',
    {
      from: email.from,
      to: email.to,
      subject: email.subject,
      text: email.text,
      ...(email.html ? { html: email.html } : {}),
      ...(email.replyTo ? { reply_to: email.replyTo } : {}),
    },
    email.idempotencyKey ? { 'idempotency-key': email.idempotencyKey } : {},
  );
  if (res.ok || (email.idempotencyKey && res.status === 409)) return;
  throw new Error(`Resend email failed: ${res.status}`);
}

export async function subscribeContact(key: string, segmentId: string, email: string): Promise<void> {
  const created = await call(key, 'POST', '/contacts', { email, unsubscribed: false, segments: [{ id: segmentId }] });
  if (created.ok) return;
  if ([401, 403, 429].includes(created.status) || created.status >= 500) throw new Error(`Resend contact failed: ${created.status}`);
  const updated = await call(key, 'PATCH', contact(email), { unsubscribed: false });
  if (!updated.ok) throw new Error(`Resend contact update failed: ${updated.status}`);
  const added = await call(key, 'POST', `${contact(email)}/segments/${encodeURIComponent(segmentId)}`, {});
  if (!added.ok && added.status !== 409) throw new Error(`Resend segment failed: ${added.status}`);
}

export async function unsubscribeContact(key: string, email: string): Promise<void> {
  const res = await call(key, 'PATCH', contact(email), { unsubscribed: true });
  if (!res.ok && res.status !== 404) throw new Error(`Resend unsubscribe failed: ${res.status}`);
}
