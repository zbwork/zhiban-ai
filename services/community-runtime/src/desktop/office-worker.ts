/** One confined process per Office operation. No model loop, shell interpolation or macros. */
import { constants } from 'node:fs';
import { mkdir, open, readFile, writeFile } from 'node:fs/promises';
import { dirname, extname, join } from 'node:path';
import { tmpdir } from 'node:os';
import { createRequire } from 'node:module';
import type PptxModule from 'pptxgenjs';
import { officeCreate, officeRead } from './office-schema.js';
import { authorizedPath, readRegularFile, validateRelativePath } from './artifacts.js';

import type { OfficeContentNode } from 'officeparser';
import { fileURLToPath } from 'node:url';

function hasPageText(node: OfficeContentNode): boolean {
  if (node.type === 'image' || node.type === 'note') return false;
  return !!node.text?.trim() || (node.children ?? []).some(hasPageText);
}

async function run(): Promise<void> {
  const chunks: Buffer[] = []; let size = 0;
  for await (const chunk of process.stdin) {
    const bytes = Buffer.from(chunk); size += bytes.length;
    if (size > 4 * 1024 * 1024) throw Error('input_limit');
    chunks.push(bytes);
  }
  const raw = Buffer.concat(chunks, size).toString('utf8');
  const command = JSON.parse(raw) as { operation: string; args: unknown; scratch?: string };
  if (command.operation === 'read') {
    const args = officeRead.parse(command.args);
    validateRelativePath(args.path);
    const ext = extname(args.path).toLowerCase();
    if (!['.doc', '.xls', '.ppt', '.docx', '.xlsx', '.pptx', '.odt', '.ods', '.odp', '.pdf', '.rtf', '.md', '.markdown', '.txt'].includes(ext)) throw Error('unsupported_format');
    const fd = await open(args.path, constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      const stat = await fd.stat();
      if (!stat.isFile() || stat.nlink !== 1 || stat.size > 32 * 1024 * 1024) throw Error('size_limit');
      let bytes = await fd.readFile();
      if (bytes.length !== stat.size) throw Error('file_changed');
      if (command.scratch) {
        // Windows redirects the converter's temp directory inside the new
        // AppContainer profile. Its parent is owned by this read operation.
        if (process.platform === 'win32') await mkdir(tmpdir(), { recursive: true });
        const inputPath = join(command.scratch, 'input' + ext);
        const outputPath = inputPath + 'x';
        await writeFile(inputPath, bytes, { flag: 'wx' });
        const { createConverter } = await import('@deepseek-ai/libreoffice-kit');
        const converter = await createConverter({
          // Native Windows conversion requires anonymous pipes, which the
          // AppContainer denies. Use the kit's bundled, in-process WASM engine.
          resolveEnginePackage: process.platform === 'win32' ? (name) => {
            if (name === '@deepseek-ai/libreoffice-kit-wasm') return createRequire(import.meta.url).resolve(name + '/package.json');
            throw Object.assign(new Error('Use the bundled WASM engine'), { code: 'MODULE_NOT_FOUND' });
          } : undefined,
          timeoutMs: 60000, maxOutputBytes: 32 * 1024 * 1024, fontMetadataCacheDirectory: false,
        });
        try {
          await converter.convert({ inputPath, outputPath });
          bytes = await readFile(outputPath);
        } finally { await converter.dispose(); }
      }
      let text: string;
      let pagesWithoutText: number[] = [];
      if (['.md', '.markdown', '.txt'].includes(ext)) {
        const bom = bytes.length >= 2 ? bytes.readUInt16BE() : 0;
        const encoding = bom === 0xfeff ? 'utf-16be' : bom === 0xfffe ? 'utf-16le' : 'utf-8';
        try {
          text = new TextDecoder(encoding, { fatal: true }).decode(bytes);
        } catch (error) {
          if (encoding !== 'utf-8') throw error;
          // Chinese Windows editors can save unmarked TXT files in the local code page.
          text = new TextDecoder('gb18030', { fatal: true }).decode(bytes);
        }
      } else if (ext === '.pdf') {
        const { getDocument } = await import('pdfjs-dist/legacy/build/pdf.mjs');
        // PDF.js's Node reader expects a filesystem directory for predefined CJK character maps.
        const cMapUrl = fileURLToPath(new URL('./cmaps/', import.meta.resolve('pdfjs-dist/package.json')));
        const task = getDocument({ data: new Uint8Array(bytes), cMapUrl, cMapPacked: true, useWorkerFetch: false, verbosity: 0 });
        try {
          const pdf = await task.promise;
          const pages: string[] = [];
          for (let i = 1; i <= pdf.numPages; i++) {
            const page = await pdf.getPage(i);
            const content = await page.getTextContent();
            const pageText = content.items.map(item => 'str' in item ? item.str + (item.hasEOL ? '\n' : '') : '').join('');
            if (!pageText.trim()) pagesWithoutText.push(i);
            pages.push(pageText);
            page.cleanup();
          }
          text = pages.join('\n');
        } finally { await task.destroy(); }
      } else {
        const { OfficeParser } = await import('officeparser');
        const ast = await OfficeParser.parseOffice(bytes, { ocr: false, extractAttachments: false });
        text = String((await ast.to('text')).value);
        if (ast.type === 'pptx') {
          const pages = ast.content.filter(node => node.type === 'slide');
          pagesWithoutText = pages.flatMap((page, i) => hasPageText(page) ? [] : [i + 1]);
        }
      }
      process.stdout.write(JSON.stringify({ format: ext.slice(1), requires_ocr: pagesWithoutText.length > 0, ...(pagesWithoutText.length ? { pages_without_text: pagesWithoutText } : {}), text: text.slice(args.offset, args.offset + args.max_chars), total_chars: text.length, truncated: args.offset + args.max_chars < text.length }));
    } finally { await fd.close(); }
    return;
  }
  const args = officeCreate.parse(command.args);
  validateRelativePath(args.path);
  if (extname(args.path).toLowerCase() !== `.${args.kind}`) throw Error('extension_mismatch');
  let bytes: Buffer;
  if (args.kind === 'docx') {
    const { Document, HeadingLevel, Packer, PageBreak, Paragraph, TextRun } = await import('docx');
    // Form feed is a page break request, but is illegal as a literal XML 1.0 character.
    const paragraphs = args.paragraphs.map((text) => new Paragraph({
      children: text.split('\f').flatMap((part, index) => index === 0 ? [new TextRun(part)] : [new PageBreak(), new TextRun(part)]),
      spacing: { after: 180 },
    }));
    const doc = new Document({ creator: 'ReadyAgent', title: args.title, sections: [{ children: [new Paragraph({ text: args.title, heading: HeadingLevel.TITLE }), ...paragraphs] }] });
    bytes = await Packer.toBuffer(doc);
  } else if (args.kind === 'xlsx') {
    const { default: ExcelJS } = await import('exceljs');
    const workbook = new ExcelJS.Workbook(); workbook.creator = 'ReadyAgent';
    const names = new Set<string>();
    for (const source of args.sheets) {
      if (names.has(source.name.toLowerCase())) throw Error('duplicate_sheet');
      names.add(source.name.toLowerCase());
      const sheet = workbook.addWorksheet(source.name, { views: [{ state: 'frozen', ySplit: 1 }] });
      sheet.columns = source.headers.map((header, index) => ({ header, key: `c${index}`, width: Math.min(40, Math.max(16, header.length * 2 + 4)) }));
      sheet.getRow(1).font = { bold: true, color: { argb: 'FFFFFFFF' } };
      sheet.getRow(1).fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF1F3D5B' } };
      for (const values of source.rows) {
        if (values.length > source.headers.length) throw Error('column_mismatch');
        sheet.addRow(values);
      }
      sheet.autoFilter = { from: { row: 1, column: 1 }, to: { row: 1, column: source.headers.length } };
    }
    bytes = Buffer.from(await workbook.xlsx.writeBuffer());
  } else {
    // PptxGenJS 4 exports CJS declarations for both entrypoints.
    const PptxGenJS = createRequire(import.meta.resolve('pptxgenjs'))('pptxgenjs') as typeof PptxModule.default;
    const { imageSize } = await import('image-size');
    const { createCanvas, loadImage } = await import('@napi-rs/canvas');
    const pptx = new PptxGenJS(); pptx.layout = 'LAYOUT_WIDE'; pptx.author = 'ReadyAgent'; pptx.title = args.title;
    pptx.theme = { headFontFace: 'Microsoft YaHei', bodyFontFace: 'Microsoft YaHei' };
    let imageBytes = 0;
    for (const [index, source] of args.slides.entries()) {
      if ('image_path' in source) {
        const file = await authorizedPath(process.cwd(), source.image_path);
        const data = await readRegularFile(file, 12 * 1024 * 1024);
        const { type, width, height } = imageSize(data);
        if (type !== 'png' || !width || !height || width * height > 16_000_000) throw Error('unsupported_format');
        // Fit the whole page without cutting off lettering when the provider rounds the aspect ratio.
        const canvas = createCanvas(1920, 1080);
        const ctx = canvas.getContext('2d');
        ctx.fillStyle = '#ffffff';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        const scale = Math.min(canvas.width / width, canvas.height / height);
        const w = Math.round(width * scale), h = Math.round(height * scale);
        ctx.drawImage(await loadImage(data), (canvas.width - w) / 2, (canvas.height - h) / 2, w, h);
        const jpg = await canvas.encode('jpeg', 94);
        imageBytes += jpg.length;
        if (imageBytes > 31 * 1024 * 1024) throw Error('size_limit');
        pptx.addSlide().addImage({data: 'image/jpeg;base64,' + jpg.toString('base64'), x: 0, y: 0, w: 40 / 3, h: 7.5});
        continue;
      }
      const slide = pptx.addSlide(); slide.background = { color: 'F8FAFC' };
      slide.addShape(pptx.ShapeType.rect, { x: 0, y: 0, w: 0.16, h: 7.5, fill: { color: '1F3D5B' }, line: { color: '1F3D5B' } });
      slide.addText(source.title, { x: 0.7, y: 0.6, w: 11.8, h: 1.0, fontSize: 30, bold: true, color: '183048', fit: 'shrink', breakLine: false });
      slide.addText(source.bullets.map((text) => ({ text, options: { bullet: { indent: 20 }, breakLine: true } })), { x: 0.85, y: 1.9, w: 11.5, h: 4.7, fontSize: 21, color: '344256', paraSpaceAfter: 18, valign: 'top', fit: 'shrink' });
      slide.addText(String(index + 1), { x: 11.7, y: 7.0, w: 0.7, h: 0.25, fontSize: 10, align: 'right', color: '6B7280' });
      if (source.notes) slide.addNotes(source.notes);
    }
    bytes = Buffer.from(await pptx.write({ outputType: 'nodebuffer', compression: true }) as Uint8Array);
  }
  if (bytes.length > 32 * 1024 * 1024 || bytes.subarray(0, 2).toString() !== 'PK') throw Error('invalid_output');
  await mkdir(dirname(args.path), { recursive: true });
  await writeFile(args.path, bytes, { flag: 'wx' });
  const summary = args.kind === 'docx' ? { title: args.title, paragraphs: args.paragraphs.length }
    : args.kind === 'pptx' ? { title: args.title, slides: args.slides.length }
    : { sheets: args.sheets.map(sheet => ({ name: sheet.name, rows: sheet.rows.length, columns: sheet.headers.length })) };
  process.stdout.write(JSON.stringify({ path: args.path, size: bytes.length, format: args.kind, summary }));
}

void run().catch((error: unknown) => {
  const code = (error as NodeJS.ErrnoException)?.code;
  const reason = error instanceof Error ? error.message : '';
  const safe = code === 'EEXIST' ? 'local.office_file_exists'
    : code === 'ENOENT' ? 'local.office_file_missing'
    : code === 'EACCES' || code === 'EPERM' ? 'local.office_access_denied'
    : ['unsupported_format', 'extension_mismatch', 'duplicate_sheet', 'column_mismatch'].includes(reason) ? 'local.office_invalid_format'
    : 'local.office_operation_failed';
  process.stderr.write(`${safe}\n`); process.exitCode = 1;
});
