# PowerPoint preview

Desktop opens `.pptx` files in the shared read-only Office surface. Each slide
retains selectable SVG text and embedded fonts. Search, zoom, slide thumbnails
and visual region annotations use the existing Office controls. Region context
includes the original file identity, slide number and normalized geometry.
PowerPoint comments and logical Word/Excel selectors are unavailable.

Static drawing comes from `office.mbt`'s `pagelayout/pptx` renderer, including
connectors (`<p:cxnSp>`), common preset shapes (`roundRect`, `ellipse`,
`triangle`, `rtTriangle`, `diamond`, `line`), `<a:custGeom>` paths, and
cross-font bundled symbol fallbacks. Drawing features it cannot reproduce
exactly (including individual glyphs absent from bundled fonts) are
approximated, and ones it cannot draw (such as tables, charts and SmartArt) are
left out; the preview lists both, with slide numbers where they apply, in the
same limitations banner as Word, next to the font replacement warnings.
Invalid packages, malformed slide XML, and unsupported or corrupt embedded font
containers still fail the preview.
The renderer's MPL-2.0 MTX decoder license and source notice are staged alongside
the viewer's runtime assets in both browser and packaged Desktop builds.

## Published dependencies

Desktop uses `moonbit-community/office-viewer@0.3.3`, which renders slides with
`moonbitlang/pagelayout@0.9.1` in its `skip_unsupported` mode
([office.mbt#685](https://github.com/moonbitlang/office.mbt/pull/685),
[office-viewer#18](https://github.com/moonbit-community/office-viewer/pull/18)).
Compilation, fonts, thumbnails, PDF runtime and license assets all come from
that pinned Viewer package. No local workspace member or asset-source override
is required for browser or packaged Desktop builds.

The public two-slide fixture in `desktop/e2e/fixtures/office` is independently
generated; its generator and provenance are included. The private reference deck
and its embedded fonts are never committed.
