/*
 * Markdown + LaTeX 回答渲染器：Markdown（marked）+ LaTeX 数学（KaTeX）。
 *
 * 用法（浏览器）：
 *   window.renderAnswer(markdownString) -> JSON 字符串 { ok, mathCount, htmlLength } / { ok:false, error }
 * 用法（Node 测试）：
 *   const { renderAnswerMarkdown } = require('./renderer.js');
 *
 * 处理顺序：先把数学片段（\[...\]、\(...\)、$$...$$、$...$）摘出来换成占位符，
 * 再交给 marked 解析 Markdown，最后把占位符替换成 KaTeX 生成的 HTML。
 * 这样 LaTeX 里的反斜杠、下划线、星号不会被 Markdown 误伤；围栏代码块里的内容不参与数学抽取。
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory(require('./vendor/katex/katex.min.js'), require('./vendor/marked.umd.js'));
  } else {
    root.AnswerRender = factory(root.katex, root.marked);
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (katexModule, markedModule) {
  'use strict';

  var katex = katexModule && katexModule.renderToString ? katexModule : (katexModule && katexModule.default) || katexModule;
  var markedLib = markedModule && markedModule.marked ? markedModule.marked : markedModule;

  function placeholder(index) {
    return 'MATHXPH' + index + 'END';
  }

  function escapeHTML(text) {
    return String(text)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // 按围栏代码块（``` / ~~~）切段，代码块内部原样保留
  function splitCodeFences(text) {
    var lines = text.split('\n');
    var segments = [];
    var codeLines = null;
    var plainLines = [];

    function flushPlain() {
      if (plainLines.length) {
        segments.push({ code: false, text: plainLines.join('\n') });
        plainLines = [];
      }
    }

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var isFence = /^\s*(```|~~~)/.test(line);
      if (isFence) {
        if (codeLines === null) {
          flushPlain();
          codeLines = [line];
        } else {
          codeLines.push(line);
          segments.push({ code: true, text: codeLines.join('\n') });
          codeLines = null;
        }
      } else if (codeLines !== null) {
        codeLines.push(line);
      } else {
        plainLines.push(line);
      }
    }
    if (codeLines !== null) segments.push({ code: true, text: codeLines.join('\n') });
    flushPlain();
    return segments;
  }

  // 把普通文本里的数学片段替换成占位符，同时收集 mathList
  function extractMath(segment, mathList) {
    var out = '';
    var i = 0;
    var n = segment.length;

    function pushMath(tex, display) {
      mathList.push({ tex: tex, display: display });
      var ph = placeholder(mathList.length - 1);
      if (display) {
        // 独立公式前后留空行，交给 marked 单独成段
        out += '\n\n' + ph + '\n\n';
      } else {
        out += ph;
      }
    }

    while (i < n) {
      var ch = segment.charAt(i);

      // \[ ... \]
      if (ch === '\\' && segment.charAt(i + 1) === '[') {
        var endBracket = segment.indexOf('\\]', i + 2);
        if (endBracket !== -1) {
          pushMath(segment.slice(i + 2, endBracket).trim(), true);
          i = endBracket + 2;
          continue;
        }
      }

      // \( ... \)
      if (ch === '\\' && segment.charAt(i + 1) === '(') {
        var endParen = segment.indexOf('\\)', i + 2);
        if (endParen !== -1) {
          pushMath(segment.slice(i + 2, endParen).trim(), false);
          i = endParen + 2;
          continue;
        }
      }

      // $$ ... $$
      if (ch === '$' && segment.charAt(i + 1) === '$') {
        var endDouble = segment.indexOf('$$', i + 2);
        if (endDouble !== -1) {
          pushMath(segment.slice(i + 2, endDouble).trim(), true);
          i = endDouble + 2;
          continue;
        }
      }

      // $ ... $（限同一行内，且内容非空）
      if (ch === '$') {
        var lineEnd = segment.indexOf('\n', i);
        if (lineEnd === -1) lineEnd = n;
        var endSingle = segment.indexOf('$', i + 1);
        if (endSingle !== -1 && endSingle < lineEnd) {
          var inner = segment.slice(i + 1, endSingle);
          if (inner.trim().length > 0) {
            pushMath(inner.trim(), false);
            i = endSingle + 1;
            continue;
          }
        }
      }

      out += ch;
      i += 1;
    }
    return out;
  }

  function renderMath(math) {
    try {
      var html = katex.renderToString(math.tex, {
        displayMode: math.display,
        throwOnError: false,
        strict: false,
        trust: false
      });
      if (math.display) {
        return '<div class="math-display">' + html + '</div>';
      }
      return '<span class="math-inline">' + html + '</span>';
    } catch (error) {
      return '<code class="math-error">' + escapeHTML(math.tex) + '</code>';
    }
  }

  function renderAnswerMarkdown(markdown) {
    var source = String(markdown == null ? '' : markdown).replace(/\r\n/g, '\n');
    var mathList = [];
    var segments = splitCodeFences(source);
    var protectedText = '';

    for (var s = 0; s < segments.length; s++) {
      var seg = segments[s];
      protectedText += seg.code ? seg.text : extractMath(seg.text, mathList);
      if (s < segments.length - 1) protectedText += '\n';
    }

    var html = markedLib.parse(protectedText, { breaks: true, gfm: true });

    for (var i = 0; i < mathList.length; i++) {
      var ph = placeholder(i);
      var rendered = renderMath(mathList[i]);
      if (mathList[i].display) {
        var paragraphRE = new RegExp('<p>\\s*' + ph + '\\s*</p>', 'g');
        html = html.replace(paragraphRE, function () { return rendered; });
      }
      if (html.indexOf(ph) !== -1) {
        html = html.split(ph).join(rendered);
      }
    }

    return { html: html, mathCount: mathList.length };
  }

  if (typeof window !== 'undefined' && typeof document !== 'undefined') {
    window.AnswerRender = { renderAnswerMarkdown: renderAnswerMarkdown };
    window.renderAnswer = function (markdown) {
      var result;
      try {
        var rendered = renderAnswerMarkdown(markdown);
        document.getElementById('content').innerHTML = rendered.html;
        result = { ok: true, mathCount: rendered.mathCount, htmlLength: rendered.html.length };
      } catch (error) {
        var content = document.getElementById('content');
        if (content) content.textContent = String(markdown == null ? '' : markdown);
        result = { ok: false, error: String(error) };
      }
      return JSON.stringify(result);
    };
  }

  return { renderAnswerMarkdown: renderAnswerMarkdown };
});
