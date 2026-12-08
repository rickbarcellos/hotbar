const API = 'https://api.resend.com';

export type Email = { from: string; to: string[]; subject: string; text: string; html?: string; replyTo?: string; idempotencyKey?: string };

async function call(key: string, path: string, body: unknown, extra: Record<string, string> = {}) {
  return fetch(`${API}${path}`, {
    method: 'POST',
    headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json', ...extra },
    body: JSON.stringify(body),
  });
}

export async function sendEmail(key: string, email: Email): Promise<void> {
  const res = await call(
    key,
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
  if (!res.ok) throw new Error(`Resend email failed: ${res.status}`);
}

export async function addToSegment(key: string, segmentId: string, email: string): Promise<void> {
  const created = await call(key, '/contacts', { email, unsubscribed: false, segments: [{ id: segmentId }] });
  if (created.ok) return;
  if ([401, 403, 429].includes(created.status) || created.status >= 500) throw new Error(`Resend contact failed: ${created.status}`);
  const added = await call(key, `/contacts/${encodeURIComponent(email)}/segments/${encodeURIComponent(segmentId)}`, {});
  if (!added.ok && added.status !== 409) throw new Error(`Resend segment failed: ${added.status}`);
}
