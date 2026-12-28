import CodeToPDF_WebLibraries
import ConverterCore
import Foundation
import JavaScriptCore

/// Runs the bundled text libraries in macOS's own JavaScript engine. They only get strings and return strings:
/// there is no page, no network and no file access, and nothing from the document is ever run.
final class ScriptEngine {
    private let context: JSContext

    init() throws {
        guard let context = JSContext() else { throw ConversionError.renderFailed }
        self.context = context
        for library in [highlightJS, markedJS, katexJS, Self.glue] { context.evaluateScript(library) }
        guard context.exception == nil, context.objectForKeyedSubscript("fc")?.isObject == true else { throw ConversionError.renderFailed }
    }

    /// One HTML string for each line. An unknown language gives plain, escaped text.
    func highlight(_ code: String, language: String?) throws -> [String] {
        guard let lines = try call("highlight", [code, language ?? ""])?.toArray() as? [String] else { throw ConversionError.renderFailed }
        return lines
    }

    /// Markdown with formulas, as Jupyter shows it.
    func markdown(_ text: String) throws -> String { try string("markdown", [text]) }

    /// A formula, with or without its dollar signs.
    func formula(_ latex: String) throws -> String { try string("formula", [latex]) }

    private func string(_ name: String, _ arguments: [Any]) throws -> String {
        guard let text = try call(name, arguments)?.toString() else { throw ConversionError.renderFailed }
        return text
    }

    private func call(_ name: String, _ arguments: [Any]) throws -> JSValue? {
        context.exception = nil
        let result = context.objectForKeyedSubscript("fc").invokeMethod(name, withArguments: arguments)
        if context.exception != nil { throw ConversionError.renderFailed }
        return result
    }

    private static let glue = #"""
        var fc = (function () {
          function escape(t) { return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
          var macros = {};  // \newcommand in one cell counts in the next ones.
          function math(tex, display) {
            try { return katex.renderToString(tex, { displayMode: display, output: "mathml", throwOnError: false, globalGroup: true, macros: macros, strict: "ignore", trust: false }); }
            catch (e) { return "<code>" + escape(tex) + "</code>"; }
          }
          function highlight(code, language) {
            var html = language && hljs.getLanguage(language) && code.length < 1000000
              ? hljs.highlight(code, { language: language, ignoreIllegals: true }).value : escape(code);
            // Colours may run over several lines, such as in a long comment: close them at each line's end and open them again.
            var open = [];
            return html.split("\n").map(function (line) {
              var start = open.join("");
              (line.match(/<span[^>]*>|<\/span>/g) || []).forEach(function (tag) { if (tag[1] === "/") open.pop(); else open.push(tag); });
              return start + line + "</span>".repeat(open.length);
            });
          }
          var renderer = {
            code: function (token) {
              var language = (token.lang || "").split(/\s/)[0];
              return '<pre class="block"><code>' + highlight(token.text, language).join("\n") + "</code></pre>\n";
            }
          };
          marked.use({ gfm: true, renderer: renderer });
          // Formulas are set aside first, or Markdown would take their _ and * for emphasis. Code is skipped.
          var pieces = /(^|\n)(```|~~~)[\s\S]*?\n\2[^\n]*|(`+)[^`][\s\S]*?\3|\\\$|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\(([\s\S]+?)\\\)|(\\begin\{(equation|align|gather|multline|eqnarray|alignat|flalign)(\*?)\}[\s\S]+?\\end\{\8\9\})|\$(?![\s\d]*\s)((?:\\[\s\S]|[^$\\])+?)\$(?!\d)/g;
          function markdown(text) {
            var formulas = [];
            function keep(tex, display) { formulas.push(math(tex, display)); return "\uE000" + (formulas.length - 1) + "\uE001"; }
            var safe = text.replace(/[\uE000\uE001]/g, "").replace(pieces, function (all, a, b, c, dollars, square, round, environment, d, e, single) {
              if (dollars !== undefined) return keep(dollars, true);
              if (square !== undefined) return keep(square, true);
              if (round !== undefined) return keep(round, false);
              if (environment !== undefined) return keep(environment.replace(/\{(multline|flalign|eqnarray)(\*?)\}/g, "{align$2}"), true);
              if (single !== undefined && !/\s$/.test(single)) return keep(single, false);
              return all;
            });
            return marked.parse(safe).replace(/\uE000(\d+)\uE001/g, function (all, n) { return formulas[+n]; });
          }
          function formula(text) {
            var t = text.trim(), m;
            if ((m = /^\$\$([\s\S]*)\$\$$/.exec(t))) return math(m[1], true);
            if ((m = /^\$([\s\S]*)\$$/.exec(t))) return math(m[1].replace(/^\\displaystyle/, ""), true);
            if ((m = /^\\\[([\s\S]*)\\\]$/.exec(t))) return math(m[1], true);
            return math(t, true);
          }
          return { highlight: highlight, markdown: markdown, formula: formula };
        })();
        """#
}
