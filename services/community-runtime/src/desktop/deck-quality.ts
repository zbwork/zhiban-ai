/** Readability and fidelity feedback for a published PPTX. Feedback only: it never blocks delivery. */
import { unzipSync } from 'fflate';
import { historyRows } from './history.js';
import type { ActiveLocalRun } from './supervisor.js';

export type DeckQualityKind = 'low_contrast' | 'small_text' | 'unsourced_number' | 'too_many_words' | 'wrapped_text';
export interface DeckQualityIssue { slide: number; kind: DeckQualityKind; text: string; detail: string }
interface Box { x: number; y: number; w: number; h: number }
interface Run { text: string; color?: string; size?: number; bold?: boolean }
/** `width` is the usable line width in EMU (box minus insets); undefined when the box does not wrap. */
interface Shape { box: Box; fill?: string; picture?: boolean; runs: Run[]; paragraphs: Run[][]; width?: number; scale: number }

const decode = (bytes?: Uint8Array) => bytes ? new TextDecoder('utf-8').decode(bytes) : '';
const unescape = (text: string) => text.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');

function luminance(hex: string): number {
  const [r, g, b] = [0, 2, 4].map(i => Number.parseInt(hex.slice(i, i + 2), 16) / 255).map(c => c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
}
export function contrast(a: string, b: string): number {
  const [l1, l2] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (l1! + 0.05) / (l2! + 0.05);
}

/** Theme colours resolved through the default clrMap (bg1→lt1, tx1→dk1); unknown references stay unknown. */
function themeColors(xml: string): Record<string, string> {
  const colors: Record<string, string> = {};
  const scheme = xml.match(/<a:clrScheme\b[\s\S]*?<\/a:clrScheme>/)?.[0] ?? '';
  for (const [, name, body] of scheme.matchAll(/<a:(dk1|lt1|dk2|lt2|accent[1-6]|hlink|folHlink)>([\s\S]*?)<\/a:\1>/g)) {
    const value = body!.match(/<a:srgbClr val="([0-9A-Fa-f]{6})"/)?.[1] ?? body!.match(/lastClr="([0-9A-Fa-f]{6})"/)?.[1];
    if (value) colors[name!] = value.toUpperCase();
  }
  Object.assign(colors, { bg1: colors['lt1'], tx1: colors['dk1'], bg2: colors['lt2'], tx2: colors['dk2'] });
  return colors;
}

/** Only an unmodified solid colour counts; transparency or lum modifiers make it unknown. */
function solidColor(xml: string, theme: Record<string, string>): string | undefined {
  const fill = xml.match(/^\s*<a:solidFill>([\s\S]*?)<\/a:solidFill>/)?.[1] ?? xml.match(/<a:solidFill>([\s\S]*?)<\/a:solidFill>/)?.[1];
  if (!fill || /<a:(alpha|lumMod|lumOff|tint|shade|satMod)\b/.test(fill)) return undefined;
  const rgb = fill.match(/<a:srgbClr val="([0-9A-Fa-f]{6})"/)?.[1];
  if (rgb) return rgb.toUpperCase();
  const scheme = fill.match(/<a:schemeClr val="(\w+)"/)?.[1];
  return scheme ? theme[scheme] : undefined;
}

function background(xml: string, theme: Record<string, string>): string | undefined {
  const bg = xml.match(/<p:bg>([\s\S]*?)<\/p:bg>/)?.[1];
  if (!bg) return undefined;
  const props = bg.match(/<p:bgPr>([\s\S]*?)<\/p:bgPr>/)?.[1];
  if (props) return /<a:(gradFill|blipFill|pattFill)\b/.test(props) ? 'unknown' : solidColor(props, theme) ?? 'unknown';
  const ref = bg.match(/<p:bgRef[^>]*>([\s\S]*?)<\/p:bgRef>/)?.[1];
  return ref ? (solidColor(`<a:solidFill>${ref}</a:solidFill>`, theme) ?? 'unknown') : 'unknown';
}

function shapes(xml: string, theme: Record<string, string>): Shape[] {
  const tree = xml.match(/<p:spTree>([\s\S]*)<\/p:spTree>/)?.[1] ?? '';
  const out: Shape[] = [];
  // Document order is paint order. Grouped children keep absolute offsets in exported decks.
  for (const [element] of tree.matchAll(/<p:(sp|pic|graphicFrame|cxnSp)\b[\s\S]*?<\/p:\1>/g)) {
    const off = element!.match(/<a:off x="(-?\d+)" y="(-?\d+)"\/>/);
    const ext = element!.match(/<a:ext cx="(\d+)" cy="(\d+)"\/>/);
    if (!off || !ext) continue;
    const box = { x: Number(off[1]), y: Number(off[2]), w: Number(ext[1]), h: Number(ext[2]) };
    const props = element!.match(/<p:spPr\b[^>]*>([\s\S]*?)<\/p:spPr>/)?.[1] ?? '';
    const picture = element!.startsWith('<p:pic') || /<a:blipFill\b/.test(props);
    const fill = /<a:noFill\/>/.test(props.split('<a:ln')[0]!) ? undefined : /<a:(gradFill|pattFill)\b/.test(props) ? 'unknown' : solidColor(props.split('<a:ln')[0]!, theme);
    const paragraphs: Run[][] = [];
    if (!element!.startsWith('<p:graphicFrame')) {
      for (const [paragraph] of element!.matchAll(/<a:p>[\s\S]*?<\/a:p>/g)) {
        const line: Run[] = [];
        for (const [, attrs, inner, text] of paragraph!.replace(/<a:br\b[^>]*?(?:\/>|>[\s\S]*?<\/a:br>)/g, '<a:r><a:rPr/><a:t>\n</a:t></a:r>').matchAll(/<a:r>\s*<a:rPr([^>]*?)(?:\/>|>([\s\S]*?)<\/a:rPr>)\s*<a:t>([\s\S]*?)<\/a:t>/g)) {
          const size = attrs!.match(/\ssz="(\d+)"/)?.[1];
          line.push({ text: unescape(text!), ...(size ? { size: Number(size) / 100 } : {}), ...(inner ? { color: solidColor(inner, theme) } : {}), ...(/\sb="1"/.test(attrs!) ? { bold: true } : {}) });
        }
        if (line.length) paragraphs.push(line);
      }
    }
    const body = element!.match(/<a:bodyPr([^>]*?)(?:\/>|>([\s\S]*?)<\/a:bodyPr>)/);
    const attr = (name: string, fallback: number) => Number(body?.[1]?.match(new RegExp(`\\s${name}="(-?\\d+)"`))?.[1] ?? fallback);
    const wraps = !/\swrap="none"/.test(body?.[1] ?? '');
    const scale = Number(body?.[2]?.match(/fontScale="(\d+)"/)?.[1] ?? 100000) / 100000;
    out.push({ box, ...(fill ? { fill } : {}), ...(picture ? { picture } : {}), runs: paragraphs.flat(), paragraphs,
      ...(wraps ? { width: box.w - attr('lIns', 91440) - attr('rIns', 91440) } : {}), scale });
  }
  return out;
}

/** Conservative advance widths in em; CJK and full-width punctuation are one em. */
function advance(char: string): number {
  if (/[\u2E80-\u9FFF\uF900-\uFAFF\uFF00-\uFFEF\u3000-\u303F]/.test(char)) return 1;
  if (char === ' ') return 0.28;
  if (/[0-9]/.test(char)) return 0.56;
  if (/[A-Z%@&]/.test(char)) return char === '%' ? 0.85 : 0.66;
  if (/[a-z]/.test(char)) return 0.52;
  if (/[.,:;'|!]/.test(char)) return 0.28;
  return 0.6;
}
/** Estimated single-line width in EMU (1pt = 12700 EMU). */
function lineWidth(line: Run[], scale: number): number {
  return line.reduce((total, run) => total + [...run.text].reduce((sum, char) => sum + advance(char), 0) * (run.size ?? 18) * scale * (run.bold ? 1.05 : 1) * 12700, 0);
}

/** "每页文字不超过 120 字" / "每页正文不超过80字" in the user's own request. */
export function slideWordLimit(source: string): number | undefined {
  const limits = [...source.matchAll(/每页(?:文字|正文|字数)?\s*(?:不超过|不多于|少于|控制在|最多)\s*(\d{2,4})\s*(?:个)?字/g)].map(match => Number(match[1]));
  // Source text is chronological: a new task or correction supersedes an older limit.
  return limits.at(-1);
}

const contains = (outer: Box, x: number, y: number) => x >= outer.x && x <= outer.x + outer.w && y >= outer.y && y <= outer.y + outer.h;
const numbers = (text: string) => new Set([...text.matchAll(/\d+(?:\.\d+)?%?/g)].map(match => match[0]));

/**
 * low_contrast: explicit text colour against the nearest known fill beneath the text centre (below 2:1 for ≥18pt, 3:1 for smaller).
 * small_text: runs below `minPt` (callers compare with the user's or skill's own requirement).
 * unsourced_number: numbers absent from the source text (ordinals up to 20 are ignored).
 */
export function deckQualityIssues(bytes: Uint8Array, opts: { minPt?: number; source?: string } = {}): DeckQualityIssue[] {
  const files = unzipSync(bytes);
  const theme = themeColors(decode(files['ppt/theme/theme1.xml']));
  const rel = (path: string, type: string) => {
    const rels = decode(files[path.replace(/([^/]+)$/, '_rels/$1.rels')]);
    const target = rels.match(new RegExp(`Type="[^"]*/${type}"[^>]*Target="([^"]+)"`))?.[1] ?? rels.match(new RegExp(`Target="([^"]+)"[^>]*Type="[^"]*/${type}"`))?.[1];
    return target ? `ppt/${target.replace(/^\.\.\//, '')}` : undefined;
  };
  const sourceNumbers = opts.source === undefined ? undefined : numbers(opts.source);
  const wordLimit = opts.source === undefined ? undefined : slideWordLimit(opts.source);
  const issues: DeckQualityIssue[] = [];
  const slideShapes: Shape[][] = [];
  const slides = Object.keys(files).filter(path => /^ppt\/slides\/slide\d+\.xml$/.test(path)).sort((a, b) => Number(a.match(/\d+/)![0]) - Number(b.match(/\d+/)![0]));
  for (const path of slides) {
    const slide = Number(path.match(/(\d+)\.xml$/)![1]);
    const xml = decode(files[path]);
    const layout = rel(path, 'slideLayout');
    const master = layout ? rel(layout, 'slideMaster') : undefined;
    const base = background(xml, theme) ?? (layout && background(decode(files[layout]), theme)) ?? (master && background(decode(files[master]), theme)) ?? 'FFFFFF';
    const list = shapes(xml, theme);
    slideShapes.push(list);
    list.forEach((shape, index) => {
      const text = shape.runs.map(run => run.text).join('').trim();
      if (!text) return;
      const cx = shape.box.x + shape.box.w / 2, cy = shape.box.y + shape.box.h / 2;
      // Own fill first, then the topmost earlier shape under the text centre, then the slide background.
      let behind: string | undefined = shape.fill;
      for (let i = index - 1; behind === undefined && i >= 0; i--) {
        const other = list[i]!;
        if (!contains(other.box, cx, cy)) continue;
        if (other.picture) behind = 'unknown';
        else if (other.fill) behind = other.fill;
      }
      behind ??= base;
      for (const run of shape.runs) {
        if (!run.text.trim()) continue;
        if (run.color && behind !== 'unknown') {
          const ratio = contrast(run.color, behind);
          // Only clearly unreadable text: brand accents on light grounds (≈2.4–3) stay acceptable for large type.
          const needed = (run.size ?? 18) >= 18 ? 2 : 3;
          if (ratio < needed) issues.push({ slide, kind: 'low_contrast', text: run.text.trim().slice(0, 40), detail: `#${run.color} 在 #${behind} 上，对比度 ${ratio.toFixed(2)}${ratio < 1.5 ? '，几乎不可见' : ''}` });
        }
        if (opts.minPt !== undefined && run.size !== undefined && run.size < opts.minPt) issues.push({ slide, kind: 'small_text', text: run.text.trim().slice(0, 40), detail: `${run.size}pt` });
      }
      // Short labels and values should sit on one line; a value split as "1860 万/元" reads wrong.
      if (shape.width !== undefined && shape.width > 0) {
        // Explicit breaks (<a:br/> or a newline inside a:t) start a new line; measure each line separately.
        const lines = shape.paragraphs.flatMap(paragraph => {
          const out: Run[][] = [[]];
          for (const run of paragraph) run.text.split(/\r?\n|\v/).forEach((part, i) => { if (i) out.push([]); if (part) out.at(-1)!.push({ ...run, text: part }); });
          return out.filter(line => line.length);
        });
        for (const line of lines) {
          const text = line.map(run => run.text).join('');
          const visible = text.replace(/\s/g, '');
          if (!visible || visible.length > 14) continue;
          const needed = lineWidth(line, shape.scale);
          if (needed > shape.width) issues.push({ slide, kind: 'wrapped_text', text: text.trim(), detail: `约需 ${(needed / 914400).toFixed(2)} 英寸，文本框可用 ${(shape.width / 914400).toFixed(2)} 英寸，会折行` });
        }
      }
    });
    if (sourceNumbers) {
      const slideText = list.flatMap(shape => shape.runs.map(run => run.text)).join(' ');
      for (const value of numbers(slideText)) {
        if (sourceNumbers.has(value) || sourceNumbers.has(value.replace(/%$/, '')) || (!value.includes('.') && !value.endsWith('%') && Number(value) <= 20)) continue;
        issues.push({ slide, kind: 'unsourced_number', text: value, detail: '原始资料中没有这个数字' });
      }
    }
  }
  if (wordLimit !== undefined) {
    // Running headers/footers repeated on most slides and bare page numbers are not slide content.
    const texts = slideShapes.map(list => list.map(shape => shape.runs.map(run => run.text).join('').trim()).filter(Boolean));
    const seen = new Map<string, number>();
    for (const list of texts) for (const text of new Set(list)) seen.set(text, (seen.get(text) ?? 0) + 1);
    const chrome = (text: string) => /^\d{1,3}(?:\s*\/\s*\d{1,3})?$/.test(text) || (texts.length >= 3 && (seen.get(text) ?? 0) >= Math.ceil(texts.length / 2));
    texts.forEach((list, index) => {
      const count = list.filter(text => !chrome(text)).join('').replace(/\s/g, '').length;
      if (count > wordLimit) issues.push({ slide: Number(slides[index]!.match(/(\d+)\.xml$/)![1]), kind: 'too_many_words', text: `${count} 字`, detail: `超过用户要求的每页 ${wordLimit} 字（不计重复页眉页脚和页码）` });
    });
  }
  return issues.sort((a, b) => a.slide - b.slide);
}

/** Bounded, readable summary for the model; the full list is capped so feedback never floods the turn. */
export function deckQualityFeedback(issues: DeckQualityIssue[]): Record<string, unknown> | undefined {
  if (!issues.length) return undefined;
  const counts = Object.fromEntries((['low_contrast', 'small_text', 'unsourced_number', 'too_many_words', 'wrapped_text'] as const).map(kind => [kind, issues.filter(issue => issue.kind === kind).length]).filter(([, count]) => count));
  return {
    quality_issues: issues.slice(0, 30), quality_counts: counts,
    quality_next_step: '文件已发布，以下为自动质检反馈：low_contrast 是文字与底色对比不足（几乎不可见须修正）；small_text 是小于 14pt 的文字，按用户或技能的字号要求核对，页码、页脚可保留；unsourced_number 是原始资料里找不到的数字，确认不是编造或推断；too_many_words 是超过用户每页字数上限的页面，精简或拆页；wrapped_text 是短标签或数值在文本框里会折行（如“1860 万/元”），加宽文本框、缩短文字或调小该处字号。修正后重新生成并发布；确属误报可说明理由后结束。',
  };
}

/** The user's own words in this conversation (current request plus earlier user turns), never assistant output. */
export function runSourceText(run: Pick<ActiveLocalRun, 'task' | 'config'>): string {
  const earlier = historyRows(run.config.history ?? '').filter(row => row['role'] === 'user').map(row => JSON.stringify(row['content'] ?? row['text'] ?? ''));
  return [...earlier, run.config.prompt ?? run.task.message].join('\n');
}

/** Feedback for a published PPTX snapshot; unreadable packages are left to the delivery gate. */
export function pptxQualityFeedback(run: Pick<ActiveLocalRun, 'task' | 'config'>, name: string, bytes: Uint8Array): Record<string, unknown> {
  if (!/\.pptx$/i.test(name)) return {};
  try { return deckQualityFeedback(deckQualityIssues(bytes, { minPt: 14, source: runSourceText(run) })) ?? {}; }
  catch { return {}; }
}
