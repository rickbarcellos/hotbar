import { BodyError, RateLimiter, isEmail, json, readBody } from './http';
import { sendEmail } from './resend';

export const MAX_BODY_BYTES = 16 * 1024;
export const MAX_MESSAGE_CHARS = 5000;
export const LINEAR_TEAM_ID = 'cd20429a-fac8-43d8-9413-054d9c7c6c1e';
export const LINEAR_LABELS = {
  customerFeedback: '966560aa-13ff-475d-96cf-f52253973c56',
  bug: '3c1c83d6-d83b-4557-824e-29c6c6e5502b',
  feature: '8f89a1ff-b5b8-47f0-a487-7d1a454283e8',
};

export type FeedbackEnv = { RESEND_API_KEY?: string; LINEAR_API_KEY?: string };
export type FeedbackKind = 'idea' | 'bug';
export type VersionInfo = { app: string; macos: string; model: string };
export type Feedback = { kind: FeedbackKind; message: string; email?: string; version?: VersionInfo };

const shortText = (v: unknown, max: number): v is string => typeof v === 'string' && v.trim().length > 0 && v.length <= max;

export function parseFeedback(body: unknown): Feedback | string {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return 'Expected a JSON object';
  const b = body as Record<string, unknown>;
  const kind = typeof b.kind === 'string' ? b.kind.toLowerCase() : '';
  if (kind !== 'idea' && kind !== 'bug') return 'kind must be idea or bug';
  const message = typeof b.message === 'string' ? b.message.trim() : '';
  if (!message) return 'message is required';
  if (message.length > MAX_MESSAGE_CHARS) return `message is longer than ${MAX_MESSAGE_CHARS} characters`;
  const feedback: Feedback = { kind, message };
  if (b.email !== undefined && b.email !== null && b.email !== '') {
    const email = typeof b.email === 'string' ? b.email.trim() : b.email;
    if (!isEmail(email)) return 'email is not valid';
    feedback.email = email;
  }
  if (b.version !== undefined && b.version !== null) {
    const v = b.version as Record<string, unknown>;
    if (typeof v !== 'object' || !shortText(v.app, 100) || !shortText(v.macos, 100) || !shortText(v.model, 100)) {
      return 'version must have app, macos and model';
    }
    feedback.version = { app: v.app.trim(), macos: v.macos.trim(), model: v.model.trim() };
  }
  return feedback;
}

const ID_ALPHABET = '23456789ABCDEFGHJKMNPQRSTVWXYZ';
export function shortId(length = 6): string {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  return Array.from(bytes, (b) => ID_ALPHABET[b % ID_ALPHABET.length]).join('');
}

const kindLabel = (kind: FeedbackKind) => (kind === 'bug' ? 'Bug' : 'Idea');

export function issueTitle(message: string): string {
  const line = message.split('\n').map((l) => l.trim()).find(Boolean) ?? 'Feedback';
  return line.length > 80 ? `${line.slice(0, 79).trimEnd()}…` : line;
}

const versionLine = (v: VersionInfo) => `Hotbar ${v.app} · macOS ${v.macos} · ${v.model}`;

export function feedbackEmail(f: Feedback, id: string) {
  const details = [`Reply to: ${f.email ?? 'not given'}`, f.version ? `Version: ${versionLine(f.version)}` : 'Version: not included'];
  return {
    from: 'Hotbar Feedback <feedback@gethotbar.app>',
    to: ['hello@gethotbar.app'],
    subject: `[${id}] ${kindLabel(f.kind)}: ${issueTitle(f.message)}`,
    text: `${f.message}\n\n—\nFeedback ${id} · ${kindLabel(f.kind)}\n${details.join('\n')}\n`,
    replyTo: f.email,
    idempotencyKey: `feedback-${id}`,
  };
}

export function issueInput(f: Feedback, id: string, stateId: string) {
  const details = [
    `**Feedback id:** ${id}`,
    `**Kind:** ${kindLabel(f.kind)}`,
    `**Reply to:** ${f.email ?? 'not given'}`,
    `**Version:** ${f.version ? versionLine(f.version) : 'not included'}`,
  ];
  return {
    teamId: LINEAR_TEAM_ID,
    stateId,
    title: issueTitle(f.message),
    description: `${f.message}\n\n---\n\n${details.join('\n')}`,
    labelIds: [LINEAR_LABELS.customerFeedback, f.kind === 'bug' ? LINEAR_LABELS.bug : LINEAR_LABELS.feature],
  };
}

async function linear<T>(key: string, query: string, variables: Record<string, unknown>): Promise<T> {
  const res = await fetch('https://api.linear.app/graphql', {
    method: 'POST',
    headers: { authorization: key, 'content-type': 'application/json' },
    body: JSON.stringify({ query, variables }),
  });
  const body = (await res.json().catch(() => ({}))) as { data?: T; errors?: { message: string }[] };
  if (!res.ok || body.errors?.length || !body.data) throw new Error(`Linear failed: ${res.status} ${body.errors?.[0]?.message ?? ''}`.trim());
  return body.data;
}

const BACKLOG_QUERY = `query Backlog($teamId: String!) {
  team(id: $teamId) { states(filter: { name: { eq: "Backlog" } }) { nodes { id } } }
}`;
const CREATE_ISSUE = `mutation CreateIssue($input: IssueCreateInput!) {
  issueCreate(input: $input) { success issue { identifier } }
}`;

export function feedbackHandler(limiter = new RateLimiter(5, 10 * 60_000), newId = shortId) {
  let backlogId: string | undefined;

  async function backlog(key: string): Promise<string> {
    if (backlogId) return backlogId;
    const data = await linear<{ team: { states: { nodes: { id: string }[] } } }>(key, BACKLOG_QUERY, { teamId: LINEAR_TEAM_ID });
    const id = data.team.states.nodes[0]?.id;
    if (!id) throw new Error('Linear failed: no Backlog state in team HOT');
    return (backlogId = id);
  }

  async function openIssue(key: string | undefined, f: Feedback, id: string): Promise<string> {
    if (!key) throw new Error('Linear is not configured');
    const data = await linear<{ issueCreate: { success: boolean; issue?: { identifier: string } } }>(key, CREATE_ISSUE, {
      input: issueInput(f, id, await backlog(key)),
    });
    if (!data.issueCreate.success) throw new Error('Linear failed: issueCreate returned success false');
    return data.issueCreate.issue?.identifier ?? '';
  }

  async function mail(key: string | undefined, f: Feedback, id: string): Promise<void> {
    if (!key) throw new Error('Resend is not configured');
    await sendEmail(key, feedbackEmail(f, id));
  }

  return async (request: Request, env: FeedbackEnv, ip: string): Promise<Response> => {
    const wait = limiter.retryAfter(ip);
    if (wait) return json(429, { error: 'Too many requests' }, { 'retry-after': String(wait) });
    let body: unknown;
    try {
      body = await readBody(request, MAX_BODY_BYTES);
    } catch (e) {
      return json(e instanceof BodyError ? e.status : 400, { error: (e as Error).message });
    }
    const feedback = parseFeedback(body);
    if (typeof feedback === 'string') return json(400, { error: feedback });

    const id = newId();
    const [email, issue] = await Promise.allSettled([mail(env.RESEND_API_KEY, feedback, id), openIssue(env.LINEAR_API_KEY, feedback, id)]);
    for (const [name, result] of [['email', email], ['issue', issue]] as const) {
      if (result.status === 'rejected') console.error(`feedback ${id}: ${name} failed: ${(result.reason as Error).message}`);
    }
    if (email.status === 'rejected' && issue.status === 'rejected') return json(502, { error: 'Could not deliver feedback' });
    return json(200, { ok: true, id });
  };
}
