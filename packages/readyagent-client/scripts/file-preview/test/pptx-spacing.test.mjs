import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { chromium } from '@playwright/test';
import JSZip from 'jszip';
import PptxGenJS from 'pptxgenjs';

test('PPTX preview respects first/last paragraph spacing without overlapping adjacent text boxes', async () => {
  const pptx = new PptxGenJS();
  pptx.layout = 'LAYOUT_WIDE';
  const slide = pptx.addSlide();
  slide.addText('回应竞品补贴', {x:1,y:1,w:4,h:.375,fontSize:18,lineSpacingMultiple:1.5,paraSpaceBefore:16,margin:0});
  slide.addText('加快素材更新', {x:1,y:1.375,w:4,h:.375,fontSize:18,margin:0});
  slide.addText('显式保留段前距', {x:1,y:2,w:4,h:1,fontSize:18,paraSpaceBefore:16,margin:0});
  slide.addText('第一段\n第二段', {x:1,y:3,w:4,h:1.5,fontSize:18,paraSpaceBefore:16,margin:0});
  const zip = await JSZip.loadAsync(await pptx.write({outputType:'nodebuffer'}));
  let xml = await zip.file('ppt/slides/slide1.xml').async('string');
  let index = 0;
  xml = xml.replace(/<a:spAutoFit\s*\/>/g, '');
  xml = xml.replace(/<a:bodyPr\b/g, m => ++index === 3 ? `${m} spcFirstLastPara="1"` : m);
  zip.file('ppt/slides/slide1.xml', xml);
  const bytes = await zip.generateAsync({type:'nodebuffer'});
  const browser = await chromium.launch({headless:true,channel:process.env.PREVIEW_BROWSER_CHANNEL || undefined});
  try {
    const page = await browser.newPage({viewport:{width:1280,height:900}});
    await page.setContent(await readFile(new URL('../../../assets/file_preview/viewer.html', import.meta.url),'utf8'));
    await page.waitForFunction(() => typeof window.previewFile === 'function');
    assert.equal(await page.evaluate(base64 => window.previewFile({format:'pptx',base64}),bytes.toString('base64')),'ready');
    async function metrics(text) {
      return page.getByText(text,{exact:true}).evaluate(el => {
        const range=document.createRange(); range.selectNodeContents(el);
        const b=range.getBoundingClientRect();
        return {top:b.top,bottom:b.bottom,margin:getComputedStyle(el.parentElement).marginTop};
      });
    }
    const first = await metrics('回应竞品补贴'), second = await metrics('加快素材更新');
    assert.ok(first.bottom <= second.top, JSON.stringify({first,second}));
    assert.equal(first.margin,'0px');
    assert.ok(parseFloat((await metrics('显式保留段前距')).margin)>20);
    assert.ok(parseFloat((await metrics('第二段')).margin)>20,'Interior paragraph spacing must remain');
    if (process.env.PPTX_CHECK_FILE) {
      // Render the original page 11 XML alone so virtualized, offscreen slides
      // cannot produce zero-sized bounds and falsely pass this regression.
      const original = await JSZip.loadAsync(await readFile(process.env.PPTX_CHECK_FILE));
      const presentation = await original.file('ppt/presentation.xml').async('string');
      const ids = presentation.match(/<p:sldId\b[^>]*\/>/g);
      original.file('ppt/presentation.xml', presentation.replace(/<p:sldIdLst>.*?<\/p:sldIdLst>/s, `<p:sldIdLst>${ids[10]}</p:sldIdLst>`));
      const base64 = await original.generateAsync({type:'base64'});
      assert.equal(await page.evaluate(base64 => window.previewFile({format:'pptx',name:'review.pptx',base64}),base64), 'ready');
      const a=await metrics('回应竞品补贴'), b=await metrics('加快素材更新');
      assert.ok(a.bottom > a.top && a.bottom<=b.top,JSON.stringify({a,b}));
      if(process.env.PPTX_CHECK_SCREENSHOT) await page.screenshot({path:process.env.PPTX_CHECK_SCREENSHOT});
    }
  } finally {await browser.close();}
});
