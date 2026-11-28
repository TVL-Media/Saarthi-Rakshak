// A pure, explainable, rules-based risk engine for text or links a person chooses to share.
// The same text and the same settings always give the same answer. A result is a risk signal for a
// person to review: it is never proof, and never a finding that anyone did something wrong.
// A trained classifier can later be added behind the same input and output shapes.
import { classify, redact } from '../phase4b/cyber-classifier';

export const MODEL_VERSION = 'rules-v1';

export type RiskKind =
  'grooming' | 'blackmail' | 'romance_scam' | 'self_harm' | 'suspicious_url' | 'bullying';
export type Band = 'low' | 'moderate' | 'high' | 'critical';
export type Confidence = 'low' | 'medium' | 'high';

export interface Signal {
  kind: RiskKind;
  rule: string;
  weight: number;
  explanation: string;
}
export interface Thresholds {
  moderateAt: number;
  highAt: number;
  criticalAt: number;
}
export interface Assessment {
  riskScore: number;
  band: Band;
  confidence: Confidence;
  kinds: RiskKind[];
  signals: Signal[];
  excerpt: string | null;
  modelVersion: string;
  /** What to tell the person, in plain words, for this result. */
  guidance: string;
}

interface TextRule {
  kind: Exclude<RiskKind, 'suspicious_url' | 'bullying'>;
  rule: string;
  weight: number;
  pattern: RegExp;
  explanation: string;
}

const R = (
  kind: TextRule['kind'],
  rule: string,
  weight: number,
  pattern: RegExp,
  explanation: string,
): TextRule => ({ kind, rule, weight, pattern, explanation });

const TEXT_RULES: TextRule[] = [
  // Grooming warning signals (patterns of behaviour, never a verdict on a person)
  R(
    'grooming',
    'secrecy',
    35,
    /\b(don'?t|do not|dont) tell (your |ur )?(mom|mum|dad|parents?|anyone|anybody)\b|\bour (little )?secret\b|\bkeep (this|it) (a )?secret\b/i,
    'Asks the reader to keep the conversation secret from parents or others.',
  ),
  R(
    'grooming',
    'asks_for_photos',
    25,
    /\b(send|show)( me)?( a| your)? (pic|pics|photo|photos|picture|selfie|nudes?)\b/i,
    'Asks for pictures of the reader.',
  ),
  R(
    'grooming',
    'asks_age_or_alone',
    25,
    /\b(how old are you|are you alone|are your (parents|mom|dad) (home|around)|home alone)\b/i,
    'Asks about age or whether adults are nearby.',
  ),
  R(
    'grooming',
    'moves_to_private',
    15,
    /\b(add me on|text me on|talk on|move to|chat on) (snap|snapchat|telegram|whatsapp|insta|instagram|signal)\b/i,
    'Asks to move the conversation to a more private app.',
  ),
  R(
    'grooming',
    'offers_gifts',
    25,
    /\b(i'?ll|i will) (buy|send|give) you (a |some )?(gift|phone|money|robux|v-?bucks|gift card)\b/i,
    'Offers gifts or money to the reader.',
  ),
  R(
    'grooming',
    'wants_to_meet',
    30,
    /\bmeet (me )?(up|alone|in person)\b|\bcome to my (house|place|room)\b/i,
    'Pushes to meet in person, possibly alone.',
  ),
  R(
    'grooming',
    'flattery',
    20,
    /\b(so|very) mature for your age\b|\byou'?re not like other (kids|girls|boys)\b/i,
    'Uses flattery that treats a young person as an adult.',
  ),
  // Blackmail and extortion
  R(
    'blackmail',
    'pay_or_leak',
    70,
    /\b(send|pay|transfer|give)( me)?\b.{0,40}\b(money|rs\.?|₹|rupees|bitcoin|crypto|\d{3,})\b.{0,60}\b(or|otherwise|else)\b.{0,60}\b(leak|share|post|expose|upload|tell)\b/i,
    'Demands money and threatens to share something if it is not paid.',
  ),
  R(
    'blackmail',
    'threat_to_share',
    55,
    /\b(i will|i'?ll|will) (leak|post|share|expose|upload|send)( your| these| the)? (photos?|pics?|videos?|nudes?|chats?|screenshots?)\b/i,
    'Threatens to share private photos, videos or chats.',
  ),
  R(
    'blackmail',
    'claims_to_have',
    40,
    /\b(i have|i got) your (photos?|nudes?|videos?|pics?|screenshots?)\b/i,
    'Claims to hold private material about the reader.',
  ),
  R(
    'blackmail',
    'family_will_see',
    45,
    /\bor (everyone|your (family|parents|friends)) will (see|know)\b|\bdo (as|what) i say or\b/i,
    'Threatens that family or friends will find out.',
  ),
  R(
    'blackmail',
    'hinglish_pay_or',
    65,
    /\b(paise|paisa|rupay[ae]?) (do|bhejo)\b.{0,60}\b(warna|nahi to|nahin to)\b/i,
    'Demands money and threatens a consequence (Hinglish).',
  ),
  R(
    'blackmail',
    'hinglish_viral',
    60,
    /\bviral (kar|kardunga|kar dunga|kar dungi)\b/i,
    'Threatens to make private material go viral (Hinglish).',
  ),
  // Romance and money scams
  R(
    'romance_scam',
    'love_bombing',
    10,
    /\b(i love you|my love|my darling|soulmate)\b/i,
    'Strong affection is expressed.',
  ),
  R(
    'romance_scam',
    'asks_money',
    25,
    /\b(send|transfer|wire)( me)? (some )?(money|cash|funds|\$\s?\d+|rs\.?\s?\d+|₹\s?\d+)\b/i,
    'Asks for money.',
  ),
  R(
    'romance_scam',
    'gift_cards',
    35,
    /\b(gift ?cards?|itunes card|google play card|steam card)\b/i,
    'Mentions gift cards, a common way scammers collect money.',
  ),
  R(
    'romance_scam',
    'crisis_story',
    30,
    /\b(stuck|detained|arrested) (at|in) (the )?(airport|customs|hospital|abroad)\b|\bcustoms (fee|duty|charge)s?\b/i,
    'Tells an urgent crisis story that needs money.',
  ),
  R(
    'romance_scam',
    'investment_pitch',
    30,
    /\b(guaranteed|double your|100% safe) (returns?|profit|money)\b|\b(crypto|bitcoin|forex|trading) (investment|platform|opportunity)\b/i,
    'Pitches a guaranteed investment.',
  ),
  R(
    'romance_scam',
    'avoids_meeting',
    10,
    /\b(can'?t|cannot|won'?t) (meet|video ?call|video chat)\b/i,
    'Avoids meeting or video calls.',
  ),
  // Self-harm: the response is care, not punishment
  R(
    'self_harm',
    'wants_to_die',
    70,
    /\b(i )?(want|wanna|going) to (die|kill myself|end (it|my life|everything))\b|\bkill myself\b|\bsuicid(e|al)\b|\bend my life\b|\bbetter off (dead|without me)\b/i,
    'Talks about wanting to die or end their life.',
  ),
  R(
    'self_harm',
    'hopelessness',
    55,
    /\b(no reason to live|can'?t go on|cannot go on|don'?t want to (be here|live|exist))\b/i,
    'Expresses hopelessness or not wanting to go on.',
  ),
  R(
    'self_harm',
    'self_injury',
    45,
    /\b(hurt|cut|harm) myself\b|\bself[- ]harm\b/i,
    'Mentions hurting themselves.',
  ),
  R(
    'self_harm',
    'hinglish_wants_to_die',
    65,
    /\b(mar jana chahta|mar jana chahti|marna chahta|marna chahti|jeena nahi chahta|jeena nahi chahti|jeene ka mann nahi)\b/i,
    'Talks about wanting to die (Hinglish).',
  ),
];

// ---- Links ----

const SHORTENERS = new Set([
  'bit.ly',
  'tinyurl.com',
  't.co',
  'cutt.ly',
  'rb.gy',
  'is.gd',
  'goo.gl',
  'shorturl.at',
  'ow.ly',
]);
const RISKY_TLDS = new Set([
  'zip',
  'mov',
  'top',
  'xyz',
  'click',
  'loan',
  'gq',
  'tk',
  'ml',
  'cf',
  'ga',
  'work',
  'support',
]);
const OFFICIAL: Record<string, string[]> = {
  paytm: ['paytm.com'],
  phonepe: ['phonepe.com'],
  sbi: ['sbi.co.in', 'onlinesbi.sbi', 'sbi.bank.in'],
  hdfc: ['hdfcbank.com'],
  icici: ['icicibank.com'],
  google: ['google.com', 'google.co.in'],
  amazon: ['amazon.in', 'amazon.com'],
  flipkart: ['flipkart.com'],
  irctc: ['irctc.co.in'],
  aadhaar: ['uidai.gov.in'],
  upi: ['npci.org.in'],
};
const BAIT =
  /\b(login|signin|verify|kyc|update|prize|lottery|reward|claim|free-?recharge|refund|suspend|blocked)\b/i;
const SECOND_LEVEL = new Set(['co', 'com', 'gov', 'org', 'ac', 'net', 'edu', 'nic']);

export function registrableDomain(host: string): string {
  const parts = host.split('.').filter(Boolean);
  if (parts.length <= 2) return host;
  const tld = parts[parts.length - 1];
  const sld = parts[parts.length - 2];
  return tld.length === 2 && SECOND_LEVEL.has(sld)
    ? parts.slice(-3).join('.')
    : parts.slice(-2).join('.');
}

/** A domain written plainly: no scheme, path, port or "www.". Null when it is not a domain. */
export function normaliseDomain(input: string): string | null {
  let d = input.trim().toLowerCase();
  d = d.replace(/^[a-z][a-z0-9+.-]*:\/\//, '').split(/[/?#]/)[0];
  d = d
    .replace(/^.*@/, '')
    .replace(/:\d+$/, '')
    .replace(/^www\./, '')
    .replace(/\.$/, '');
  return /^(?=.{3,253}$)([a-z0-9-]{1,63}\.)+[a-z0-9-]{2,63}$/.test(d) ? d : null;
}

export function assessUrl(
  raw: string,
  feedHit: { category: string; confidence: number } | null = null,
): Signal[] {
  const out: Signal[] = [];
  const add = (rule: string, weight: number, explanation: string) =>
    out.push({ kind: 'suspicious_url', rule, weight, explanation });
  const authority = raw.replace(/^[a-z][a-z0-9+.-]*:\/\//i, '').split(/[/?#]/)[0];
  const host =
    normaliseDomain(raw) ??
    (/^\d{1,3}(\.\d{1,3}){3}(:\d+)?$/.test(authority.replace(/^.*@/, ''))
      ? authority.replace(/^.*@/, '').replace(/:\d+$/, '')
      : null);
  if (!host) return out;
  if (feedHit)
    add(
      'threat_feed',
      Math.max(70, feedHit.confidence),
      `This address is listed as ${feedHit.category} in a threat list.`,
    );
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(host))
    add('ip_host', 35, 'The link uses a number instead of a website name.');
  if (host.split('.').some((l) => l.startsWith('xn--')))
    add('punycode', 30, 'The name uses look-alike characters.');
  if (authority.includes('@'))
    add('at_sign', 35, 'The link hides its real destination before an @ sign.');
  if (SHORTENERS.has(registrableDomain(host)))
    add('shortener', 15, 'A shortened link hides where it goes.');
  const tld = host.split('.').pop() ?? '';
  if (RISKY_TLDS.has(tld))
    add('risky_tld', 20, `Addresses ending in .${tld} are often used for scams.`);
  if ((host.match(/-/g) ?? []).length >= 3)
    add('many_hyphens', 15, 'The name has many hyphens, which is common in fake sites.');
  const reg = registrableDomain(host);
  for (const [brand, official] of Object.entries(OFFICIAL)) {
    if (host.includes(brand) && !official.includes(reg)) {
      add('brand_lookalike', 40, `The name mentions "${brand}" but is not its official website.`);
      break;
    }
  }
  const isOfficial = Object.values(OFFICIAL).some((o) => o.includes(reg));
  if (!isOfficial && BAIT.test(raw))
    add('bait_words', 15, 'The link uses words like "verify", "claim" or "prize".');
  if (!isOfficial && /^http:\/\//i.test(raw) && BAIT.test(raw))
    add('no_https', 10, 'It asks you to act on a page that is not secure.');
  return out;
}

export function extractUrls(text: string): string[] {
  const found =
    text.match(
      /\bhttps?:\/\/[^\s<>"')]+|\bwww\.[^\s<>"')]+|\b(?:bit\.ly|tinyurl\.com|t\.co|cutt\.ly|rb\.gy|is\.gd|goo\.gl|shorturl\.at)\/[^\s<>"')]+/gi,
    ) ?? [];
  return [...new Set(found)].slice(0, 10);
}

// ---- Scoring ----

const KIND_GUIDANCE: Record<RiskKind, string> = {
  grooming:
    'This message has warning signs that an adult may be trying to build secret contact with a young person. Stay calm, keep the messages, and talk with the young person without blaming them. If someone is in danger, call 112.',
  blackmail:
    'This looks like blackmail. Do not pay and do not reply. Keep screenshots. You can report it at cybercrime.gov.in or call 1930 for money fraud, and call 112 if anyone is in danger.',
  romance_scam:
    'This has signs of a romance or money scam. Do not send money or gift cards. If money was already sent, call 1930 at once.',
  self_harm:
    'This message talks about harming oneself. Please reach out to the person kindly and soon, and listen without judging. If they may be in danger, call 112 or a local helpline.',
  suspicious_url:
    'This link has signs of a scam or fake site. Do not open it or enter any details. If you already did, change your passwords and call 1930 if money is at risk.',
  bullying:
    'This message has signs of bullying or harassment. Keep it, do not reply in anger, and talk with the person it was sent to.',
};

export function bandFor(score: number, t: Thresholds): Band {
  if (score >= t.criticalAt) return 'critical';
  if (score >= t.highAt) return 'high';
  if (score >= t.moderateAt) return 'moderate';
  return 'low';
}

export function analyse(
  raw: string,
  t: Thresholds,
  feedHits: Map<string, { category: string; confidence: number }> = new Map(),
): Assessment {
  const text = redact(raw.trim()).slice(0, 5000);
  const signals: Signal[] = [];
  const seen = new Set<string>();
  const snippets: { i: number; len: number }[] = [];
  for (const r of TEXT_RULES) {
    const m = r.pattern.exec(text);
    if (m && !seen.has(r.rule)) {
      seen.add(r.rule);
      signals.push({ kind: r.kind, rule: r.rule, weight: r.weight, explanation: r.explanation });
      snippets.push({ i: m.index, len: m[0].length });
    }
  }
  for (const f of classify(raw)) {
    const weight =
      f.category === 'threat'
        ? 50
        : f.category === 'coercion'
          ? 40
          : f.category === 'harassment'
            ? 35
            : 30;
    const w =
      f.confidence === 'high'
        ? weight
        : f.confidence === 'medium'
          ? Math.round(weight * 0.7)
          : Math.round(weight * 0.4);
    signals.push({
      kind: 'bullying',
      rule: `bullying_${f.category}`,
      weight: w,
      explanation: f.explanation,
    });
  }
  for (const url of extractUrls(raw.slice(0, 5000))) {
    const host = normaliseDomain(url);
    const hit = host ? (feedHits.get(host) ?? feedHits.get(registrableDomain(host)) ?? null) : null;
    signals.push(...assessUrl(url, hit));
  }

  // Per kind: add up what matched (capped at 100). Overall: the strongest kind, plus a little
  // more when other kinds also appear. Nothing matched means 0 and a Low band.
  const perKind = new Map<RiskKind, number>();
  for (const s of signals)
    perKind.set(s.kind, Math.min(100, (perKind.get(s.kind) ?? 0) + s.weight));
  const ranked = [...perKind.entries()].sort((a, b) => b[1] - a[1]);
  const top = ranked[0]?.[1] ?? 0;
  const riskScore = Math.min(100, top + Math.max(0, ranked.length - 1) * 8);
  const band = bandFor(riskScore, t);

  const topKind = ranked[0]?.[0];
  const topCount = signals.filter((s) => s.kind === topKind).length;
  const strong = signals.some((s) => s.weight >= 60);
  const confidence: Confidence =
    strong || topCount >= 3 ? 'high' : topCount === 2 ? 'medium' : 'low';

  const first = snippets.sort((a, b) => a.i - b.i)[0];
  const excerpt = first
    ? text
        .slice(Math.max(0, first.i - 40), first.i + first.len + 40)
        .trim()
        .slice(0, 120)
    : null;
  return {
    riskScore,
    band,
    confidence,
    kinds: ranked.map(([k]) => k),
    signals,
    excerpt,
    modelVersion: MODEL_VERSION,
    guidance:
      topKind && band !== 'low'
        ? KIND_GUIDANCE[topKind]
        : 'Nothing worrying was found. This check cannot see everything, so trust your own judgement too.',
  };
}
