// Counterpart of `vscode/src/vs/editor/contrib/folding/browser/syntaxRangeProvider.ts`
// (checked-in vscode submodule): folding ranges that come from the language
// itself rather than from indentation. Monaco asks a language's registered
// `FoldingRangeProvider`s; here the shared highlighting engine
// (`bobzhang/codemirror-lang`) finds every range in one pass of the
// language's tokenizer, from the fold rules the language declares
// (`@highlight.Tokenizer::folding`): brackets, block comments, runs of line
// comments, region markers, Markdown headings, embedded languages, and
// MoonBit's declaration outline.
//
// Deviations: there is no provider registry, cancellation or `foldingRangeKind`
// sanitising; the host picks this provider when the model's language has fold
// rules, and the indentation provider otherwise.

///|
/// Marks a fold over a run of plain line comments (a copyright header, say).
/// A collapsed run keeps its first line visible with the ordinary trailing
/// ellipsis.
pub const COMMENT_RUN_FOLDING_RANGE_TYPE : String = "editor.commentRun"

///|
/// Marks a declaration body whose closing line also starts the next
/// declaration (`}; let x = 1`). The fold stops at the line before, so the
/// closing line stays visible, with the ordinary ellipsis.
pub const OUTLINE_BODY_CONTENTS_FOLDING_RANGE_TYPE : String = "editor.outlineBodyContents"

///|
/// The syntax range provider: folding ranges from the engine's fold pass over
/// the model's text.
struct SyntaxRangeProvider {
  editor_model : @model.TextModel
  tokenizer : @highlight.Tokenizer
  folding_ranges_limit : FoldingLimitReporter
  tab_size : Int32
}

///|
/// A provider folding `editor_model` with `tokenizer`, which should declare
/// fold rules (`Tokenizer::folding` not empty); a tokenizer without rules
/// finds no ranges. `tab_size` measures indentation for the `Indentation`
/// rule.
pub fn SyntaxRangeProvider::SyntaxRangeProvider(
  editor_model : @model.TextModel,
  tokenizer : @highlight.Tokenizer,
  folding_ranges_limit : FoldingLimitReporter,
  tab_size~ : Int32 = 4,
) -> SyntaxRangeProvider {
  { editor_model, tokenizer, folding_ranges_limit, tab_size, }
}

///|
/// `compute` (`syntaxRangeProvider.ts:40`): the model's folding ranges, at
/// most the reporter's limit of them, outermost first when the limit applies.
///
/// Ranges are whole lines (`@fold.Folds::lines`), 1-based, with their first
/// line kept visible. Declaration bodies (`Kind::Declaration`) are openseek's
/// outline folds: one ending at its `}` hides through the closing line and is
/// typed `OUTLINE_BODY_FOLDING_RANGE_TYPE`, so the collapsed header reads as
/// the whole declaration; one whose closing line goes on with the next
/// declaration stops before it, typed `OUTLINE_BODY_CONTENTS_FOLDING_RANGE_TYPE`.
/// Runs of line comments are typed `COMMENT_RUN_FOLDING_RANGE_TYPE`.
pub fn SyntaxRangeProvider::compute(
  self : SyntaxRangeProvider,
) -> FoldingRegions {
  let snapshot = self.editor_model.snapshot
  let limit = (self.folding_ranges_limit.limit)()
    .max(0)
    .min(MAX_FOLDING_REGIONS)
  let folds = @fold.collect(
    self.tokenizer,
    snapshot.get_value(),
    tab_size=self.tab_size,
    limit~,
  )
  (self.folding_ranges_limit.update)(
    folds.total,
    if folds.total > limit {
      Some(limit)
    } else {
      None
    },
  )
  let line_text = (line : Int32) => snapshot.line_text(line)[:]
  // A declaration's whole-line fold keeps its closing line visible; the
  // range itself tells whether that line holds only the `}`.
  let declarations : Map[Int32, @fold.Range] = Map([])
  for range in folds.ranges {
    if range.kind is Declaration && !declarations.contains(range.from.line) {
      declarations[range.from.line] = range
    }
  }
  let ranges = [
    for line_range in folds.lines(line_text) => {
      let start = line_range.start + 1
      match line_range.kind {
        LineComments =>
          FoldRange(
            start,
            line_range.end + 1,
            type_=COMMENT_RUN_FOLDING_RANGE_TYPE,
          )
        Declaration =>
          match declarations.get(line_range.start) {
            Some(range) if line_text(range.to.line).get(range.to.ch)
              is Some('}') =>
              FoldRange(
                start,
                range.to.line + 1,
                type_=OUTLINE_BODY_FOLDING_RANGE_TYPE,
              )
            _ =>
              FoldRange(
                start,
                line_range.end + 1,
                type_=OUTLINE_BODY_CONTENTS_FOLDING_RANGE_TYPE,
              )
          }
        _ => FoldRange(start, line_range.end + 1)
      }
    }
  ]
  FoldingRegions::from_fold_ranges(ranges)
}

///|
fn SyntaxRangeProvider::dispose(self : SyntaxRangeProvider) -> Unit {
  ignore(self)
}

///|
/// The provider a folding controller computes ranges with — Monaco's
/// `RangeProvider` interface over its two implementations.
pub(all) enum RangeProvider {
  Indent(IndentRangeProvider)
  Syntax(SyntaxRangeProvider)
}

///|
/// The provider's current folding ranges.
pub fn RangeProvider::compute(self : RangeProvider) -> FoldingRegions {
  match self {
    Indent(provider) => provider.compute()
    Syntax(provider) => provider.compute()
  }
}

///|
fn RangeProvider::dispose(self : RangeProvider) -> Unit {
  match self {
    Indent(provider) => provider.dispose()
    Syntax(provider) => provider.dispose()
  }
}
