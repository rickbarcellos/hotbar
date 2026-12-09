const API = 'https://api.resend.com';

export type Email = { from: string; to: string[]; subject: string; text: string; html?: string; replyTo?: string; scheduledAt?: string; idempotencyKey?: string };
export type Delivery = 'scheduled' | 'canceled' | 'sent';

async function call(key: string, method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
  return fetch(`${API}${path}`, {
    method,
    headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json', ...headers },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

const contact = (email: string) => `/contacts/${encodeURIComponent(email)}`;

export async function sendEmail(key: string, email: Email): Promise<string | null> {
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
      ...(email.scheduledAt ? { scheduled_at: email.scheduledAt } : {}),
    },
    email.idempotencyKey ? { 'idempotency-key': email.idempotencyKey } : {},
  );
  if (res.ok) return ((await res.json()) as { id: string }).id;
  if (email.idempotencyKey && res.status === 409) return null;
  throw new Error(`Resend email failed: ${res.status}`);
}

export async function cancelEmail(key: string, id: string): Promise<void> {
  const res = await call(key, 'POST', `/emails/${encodeURIComponent(id)}/cancel`);
  if (!res.ok) throw new Error(`Resend cancel failed: ${res.status}`);
}

export async function emailStatus(key: string, id: string): Promise<Delivery> {
  const res = await call(key, 'GET', `/emails/${encodeURIComponent(id)}`);
  if (res.status === 404) return 'sent';
  if (!res.ok) throw new Error(`Resend email lookup failed: ${res.status}`);
  const { last_event } = (await res.json()) as { last_event?: string };
  return last_event === 'scheduled' || last_event === 'canceled' ? last_event : 'sent';
}

export async function hasContact(key: string, email: string): Promise<boolean> {
  const res = await call(key, 'GET', contact(email));
  if (res.status === 404) return false;
  if (!res.ok) throw new Error(`Resend contact lookup failed: ${res.status}`);
  return true;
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

export async function optOutContact(key: string, email: string): Promise<void> {
  const updated = await call(key, 'PATCH', contact(email), { unsubscribed: true });
  if (updated.ok) return;
  if (updated.status !== 404) throw new Error(`Resend opt-out failed: ${updated.status}`);
  const created = await call(key, 'POST', '/contacts', { email, unsubscribed: true });
  if (!created.ok) throw new Error(`Resend opt-out failed: ${created.status}`);
}
