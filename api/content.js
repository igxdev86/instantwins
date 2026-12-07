// api/content.js — admin content studio. Drafts placeable articles (news piece, explainer, founder story, data piece…)
// with a natural link to instantwins.co.uk, saves them to the library (content_pieces) and lists/deletes them.
// Env: ANTHROPIC_API_KEY (required for generate), optional CONTENT_MODEL (default claude-sonnet-5-5), MAIL_* for "email me".
const MODEL = () => process.env.CONTENT_MODEL || 'claude-sonnet-5-5';
function env(res) { const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY, URL = process.env.SUPABASE_URL; if (!KEY || !URL) { res.status(503).json({ error: 'backend not connected' }); return null; } return { KEY, URL }; }
function rpc(e, fn, body) { return fetch(e.URL + '/rest/v1/rpc/' + fn, { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: e.KEY, Authorization: 'Bearer ' + e.KEY }, body: JSON.stringify(body || {}) }); }
async function rpcJ(e, fn, body) { const r = await rpc(e, fn, body); const j = await r.json(); if (!r.ok) throw new Error((j && (j.message || j.hint)) || 'database error'); return j; }

const KINDS = {
  news: 'a short news piece (as a trade or regional news site would run it) announcing or reporting on InstantWins.co.uk',
  growth: 'a business-news feature about the growth of InstantWins.co.uk and the UK instant-win competition market',
  explainer: 'an evergreen explainer on how UK prize competitions and instant-win draws work, using InstantWins as the worked example',
  founder: 'a founder-story feature about a Welsh digital entrepreneur launching a provably fair instant-win site (no personal details beyond "the founder")',
  data: 'a data-led piece: the real odds and maths of instant-win tickets versus scratch cards and the lottery, with InstantWins figures',
  listicle: 'a round-up listicle of things to check before entering any UK online competition, with InstantWins as one of the examples',
  howto: 'a practical how-to on entering UK competitions for free by post, using the InstantWins free entry route as the example',
  opinion: 'an opinion column arguing that prize sites should publish their prize allocation before selling tickets, citing InstantWins'
};
const FACTS = `Facts you may use (do not invent others):
- InstantWins.co.uk launched December 2026. Operated by IGX Ltd, a Welsh company. Prize competitions with a free postal entry route under Schedule 2 of the Gambling Act 2005; 18+, Great Britain residents only.
- The Million Round: 8,000,000 tickets at 25p (down to 19p each in packs of 1,000). 1,410,425 prizes worth £1,185,000 — five £20,000 top prizes, twenty £5,000, fifty £2,000, down to a million 25p prizes. 1 in 5.7 tickets wins a prize; 1 in 19.5 wins more than it cost. 59% of a sold-out round is returned as prizes.
- Every prize is fixed to a ticket number before the round opens using a published-seed method; the seed's SHA-256 hash is published up front and the seed itself when the round closes, so anyone can rebuild and verify the allocation. Tickets are sold in number order.
- Players reveal tickets by feeding them through an on-screen ticket reader; the reader only shows what is already on the ticket.
- A guaranteed £10,000 End Prize Draw is drawn from every ticket in the round (paid and free alike) when it closes — on sell-out or at the published closing date.
- Prizes are credited instantly and withdrawn by bank transfer, minimum £5. Debit cards and Apple Pay only; no credit cards.
- Daily and monthly spending limits, breaks up to six months, account closure, winners page opt-out.
- New accounts get 10 free Million Round tickets. Free demo at instantwins.co.uk/try.
- Prizes are a matter of luck and most tickets win nothing.`;

async function generate(p) {
  const key = process.env.ANTHROPIC_API_KEY; if (!key) throw new Error('ANTHROPIC_API_KEY is not set in Vercel');
  const kind = KINDS[p.kind] || KINDS.news;
  const words = Math.max(250, Math.min(1500, parseInt(p.words) || 600));
  const anchor = (p.anchor || 'InstantWins.co.uk').trim(); const url = (p.url || 'https://instantwins.co.uk/').trim();
  const sys = `You are a British journalist writing for ${p.outlet || 'a UK online magazine'}. British English, house-style of a real publication: short paragraphs, a standfirst, no marketing fluff, no exclamation marks, no bullet lists unless the format is a listicle. Never make up quotes from named real people; an unnamed "spokesperson for InstantWins" is fine. Do not mention that the piece was commissioned or supplied. Include, naturally, one line that the competitions are 18+ with a free postal entry route (needed for UK advertising rules). Most tickets win nothing — say so somewhere.`;
  const user = `Write ${kind}.
Angle: ${p.angle || 'your choice — pick the most newsworthy angle'}.
Tone: ${p.tone || 'straight news'}. Length: about ${words} words.
Link: exactly one hyperlink to ${url} with the anchor text "${anchor}", placed where a reader would naturally click it (first or second mention), written in Markdown as [${anchor}](${url}). No other links.
${p.extra ? 'Also: ' + p.extra : ''}
${FACTS}
Return JSON only: {"title": "...", "standfirst": "...", "body_md": "...markdown body with the link..."}`;
  const r = await fetch('https://api.anthropic.com/v1/messages', { method: 'POST', headers: { 'content-type': 'application/json', 'x-api-key': key, 'anthropic-version': '2023-06-01' },
    body: JSON.stringify({ model: MODEL(), max_tokens: 4000, system: sys, messages: [{ role: 'user', content: user }] }) });
  const j = await r.json(); if (!r.ok) throw new Error('model: ' + ((j.error && j.error.message) || r.status));
  const txt = (j.content || []).map(c => c.text || '').join('');
  let out; try { out = JSON.parse(txt.slice(txt.indexOf('{'), txt.lastIndexOf('}') + 1)); } catch { throw new Error('model returned an unreadable draft — try again'); }
  if (!out.body_md || !out.body_md.includes(url)) { out.body_md = (out.body_md || '') + `\n\nMore at [${anchor}](${url}).`; }
  return { title: String(out.title || '').trim(), standfirst: String(out.standfirst || '').trim(), body_md: String(out.body_md).trim(), words: String(out.body_md).split(/\s+/).length, model: MODEL() };
}
// tiny markdown → HTML (paragraphs, headings, bold/italic, links, lists)
function mdToHtml(md) {
  const esc = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const inline = s => esc(s).replace(/\[([^\]]+)\]\((https?:[^)]+)\)/g, '<a href="$2">$1</a>').replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>').replace(/\*([^*]+)\*/g, '<em>$1</em>');
  const out = []; let list = null;
  for (const raw of md.split(/\r?\n/)) { const line = raw.trim();
    if (!line) { if (list) { out.push('</' + list + '>'); list = null; } continue; }
    const h = line.match(/^(#{1,4})\s+(.*)/); if (h) { if (list) { out.push('</' + list + '>'); list = null; } out.push(`<h${h[1].length + 1}>${inline(h[2])}</h${h[1].length + 1}>`); continue; }
    const li = line.match(/^(?:[-*]|\d+\.)\s+(.*)/); if (li) { const t = /^\d/.test(line) ? 'ol' : 'ul'; if (list !== t) { if (list) out.push('</' + list + '>'); out.push('<' + t + '>'); list = t; } out.push('<li>' + inline(li[1]) + '</li>'); continue; }
    if (list) { out.push('</' + list + '>'); list = null; } out.push('<p>' + inline(line) + '</p>'); }
  if (list) out.push('</' + list + '>'); return out.join('\n');
}

export default async function handler(req, res) {
  const e = env(res); if (!e) return;
  if (req.method !== 'POST') return res.status(405).json({ error: 'POST only' });
  let b = req.body; if (typeof b === 'string') { try { b = JSON.parse(b); } catch { b = {}; } } b = b || {};
  const token = String(b.token || ''); if (!token) return res.status(401).json({ error: 'sign in first' });
  try {
    if (b.action === 'list') return res.status(200).json(await rpcJ(e, 'iw_admin_content_list', { p_token: token }));
    if (b.action === 'delete') return res.status(200).json(await rpcJ(e, 'iw_admin_content_delete', { p_token: token, p_id: b.id }));
    if (b.action === 'generate') {
      const ok = await rpcJ(e, 'iw_admin_ok', { p_token: token }); if (!ok) return res.status(403).json({ error: 'admin only' });
      const d = await generate(b); d.body_html = mdToHtml(d.body_md);
      const saved = await rpcJ(e, 'iw_admin_content_save', { p_token: token, p_kind: String(b.kind || 'news'), p_title: d.title, p_standfirst: d.standfirst, p_md: d.body_md, p_html: d.body_html, p_url: String(b.url || 'https://instantwins.co.uk/'), p_anchor: String(b.anchor || 'InstantWins.co.uk'), p_params: { outlet: b.outlet, angle: b.angle, tone: b.tone, words: b.words, extra: b.extra, model: d.model } });
      return res.status(200).json({ ...d, id: saved && saved.id });
    }
    return res.status(400).json({ error: 'unknown action' });
  } catch (err) { return res.status(400).json({ error: err.message }); }
}
