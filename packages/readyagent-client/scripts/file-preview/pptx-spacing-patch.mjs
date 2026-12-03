// Compatibility fix for the pinned 1.2.2 renderer. DrawingML bodyPr defaults
// spcFirstLastPara to false: first/last paragraph spacing is not an inset.
// https://learn.microsoft.com/en-us/dotnet/api/documentformat.openxml.drawing.bodyproperties.useparagraphspacing
// Apply only during bundling; never rewrite a user's PPTX or installed modules.
export function fixPptxParagraphSpacing(source) {
  const old = 'const D = (i == null ? void 0 : i.trimOuterParagraphSpacing) && x === f, I = (i == null ? void 0 : i.trimOuterParagraphSpacing) && x === h;';
  if (source.split(old).length !== 2) throw new Error('PPTX renderer changed: review paragraph spacing compatibility patch');
  return source.replace(old, `const edgeSpacing = r.bodyProperties?.attr("spcFirstLastPara") ?? r.layoutBodyProperties?.attr("spcFirstLastPara"), trimEdges = edgeSpacing !== "1" && edgeSpacing !== "true", D = trimEdges && x === 0, I = trimEdges && x === r.paragraphs.length - 1;`);
}
