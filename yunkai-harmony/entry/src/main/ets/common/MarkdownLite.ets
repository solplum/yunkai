import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { ThemeTokens } from '../theme/ThemeTokens';
import { CopyMorphBtn } from '../pages/components/MicroWidgets';

export class MdSpan {
  text: string = '';
  bold: boolean = false;
  italic: boolean = false;
  code: boolean = false;
}

export class MdLine {
  kind: string = 'p';
  body: string = '';
}

export class MdBlock {
  kind: string = 'p'; // 'h' | 'li' | 'p' | 'blank' | 'code'
  body: string = '';
  lang: string = '';
}

export function mdLineKind(line: string): string {
  const t: string = line.trimEnd();
  if (t === '') { return 'blank'; }
  if (t.startsWith('### ') || t.startsWith('## ') || t.startsWith('# ')) { return 'h'; }
  if (t.startsWith('- ') || t.startsWith('* ')) { return 'li'; }
  return 'p';
}

export function mdStrip(line: string): string {
  const t: string = line.trimEnd();
  if (t.startsWith('### ')) { return t.substring(4); }
  if (t.startsWith('## ')) { return t.substring(3); }
  if (t.startsWith('# ')) { return t.substring(2); }
  if (t.startsWith('- ') || t.startsWith('* ')) { return t.substring(2); }
  return t;
}

export function mdInlineSpans(text: string): MdSpan[] {
  const out: MdSpan[] = [];
  let buf: string = '';
  let i: number = 0;
  const flush = (): void => {
    if (buf !== '') {
      const s: MdSpan = new MdSpan();
      s.text = buf;
      out.push(s);
      buf = '';
    }
  };
  while (i < text.length) {
    if (text.startsWith('**', i)) {
      const end: number = text.indexOf('**', i + 2);
      if (end > i + 1) {
        flush();
        const s: MdSpan = new MdSpan();
        s.text = text.substring(i + 2, end);
        s.bold = true;
        out.push(s);
        i = end + 2;
      } else { buf += text[i]; i++; }
    } else if (text[i] === '`') {
      const end: number = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        const s: MdSpan = new MdSpan();
        s.text = text.substring(i + 1, end);
        s.code = true;
        out.push(s);
        i = end + 1;
      } else { buf += text[i]; i++; }
    } else if (text[i] === '*' && (i + 1 >= text.length || text[i + 1] !== '*')) {
      const end: number = text.indexOf('*', i + 1);
      if (end > i + 1) {
        flush();
        const s: MdSpan = new MdSpan();
        s.text = text.substring(i + 1, end);
        s.italic = true;
        out.push(s);
        i = end + 1;
      } else { buf += text[i]; i++; }
    } else {
      buf += text[i];
      i++;
    }
  }
  flush();
  return out;
}

export function parseMdBlocks(text: string): MdBlock[] {
  const lines: string[] = text.split('\n');
  const out: MdBlock[] = [];
  let i: number = 0;
  while (i < lines.length) {
    const trimmed: string = lines[i].trimEnd();
    if (trimmed.startsWith('```')) {
      const lang: string = trimmed.substring(3).trim();
      const buf: string[] = [];
      i++;
      while (i < lines.length && !lines[i].trimEnd().startsWith('```')) {
        buf.push(lines[i]);
        i++;
      }
      if (i < lines.length) { i++; }
      const b: MdBlock = new MdBlock();
      b.kind = 'code';
      b.lang = lang !== '' ? lang : 'code';
      b.body = buf.join('\n');
      out.push(b);
    } else {
      const b: MdBlock = new MdBlock();
      b.kind = mdLineKind(lines[i]);
      b.body = mdStrip(lines[i]);
      out.push(b);
      i++;
    }
  }
  return out;
}

@Component
export struct MarkdownText {
  @Prop text: string = '';
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onCopyCode: () => void = (): void => {};

  @Builder
  spansOf(body: string) {
    ForEach(mdInlineSpans(body), (s: MdSpan, i: number) => {
      if (s.bold && s.code) {
        Span(s.text)
          .fontWeight(FontWeight.Bold)
          .fontFamily('monospace')
          .fontColor(this.scheme.inlineCodeText)
      } else if (s.bold) {
        Span(s.text).fontWeight(FontWeight.Bold)
      } else if (s.italic) {
        Span(s.text).fontStyle(FontStyle.Italic)
      } else if (s.code) {
        Span(s.text)
          .fontFamily('monospace')
          .fontColor(this.scheme.inlineCodeText)
      } else {
        Span(s.text)
      }
    }, (s: MdSpan, i: number) => `${i}_${s.text}`)
  }

  @Builder
  blockNode(bl: MdBlock) {
    if (bl.kind === 'code') {
      Column({ space: 6 }) {
        Row() {
          Text(bl.lang.toUpperCase())
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .letterSpacing(0.8)
            .fontColor('#A1A1AA')
            .fontFamily('monospace')
            .layoutWeight(1)
          CopyMorphBtn({
            content: bl.body,
            darkSurface: true,
            onCopied: (): void => { this.onCopyCode(); }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Divider().strokeWidth(0.5).color('#24FFFFFF')

        Text(bl.body)
          .fontSize(12)
          .lineHeight(18)
          .fontFamily('monospace')
          .fontColor(this.scheme.codeText)
          .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 10 })
      .margin({ top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(this.scheme.codeBg)
      .border({
        width: ThemeTokens.BORDER_W,
        color: '#24FFFFFF'
      })
    } else if (bl.kind === 'h') {
      Text(bl.body)
        .fontSize(16)
        .lineHeight(25)
        .letterSpacing(-0.2)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.scheme.textHi)
        .fontFamily(ThemeTokens.FONT_SORA)
    } else if (bl.kind === 'li') {
      Text() {
        Span('• ')
        this.spansOf(bl.body)
      }
      .fontSize(14)
      .lineHeight(23)
      .fontColor(this.scheme.textHi)
      .fontFamily(ThemeTokens.FONT_SORA)
    } else if (bl.kind === 'blank') {
      Text(' ')
        .fontSize(14)
        .lineHeight(12)
    } else {
      Text() {
        this.spansOf(bl.body)
      }
      .fontSize(14)
      .lineHeight(23)
      .fontColor(this.scheme.textHi)
      .fontFamily(ThemeTokens.FONT_SORA)
    }
  }

  build() {
    Column({ space: 1 }) {
      ForEach(parseMdBlocks(this.text), (bl: MdBlock, i: number) => {
        this.blockNode(bl)
      }, (bl: MdBlock, i: number) => `bl_${i}_${bl.kind}_${bl.body.length}`)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }
}
