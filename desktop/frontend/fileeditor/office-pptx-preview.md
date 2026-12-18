# PowerPoint preview

Desktop opens `.pptx` files in the shared read-only Office viewer. Slides use
selectable SVG text and embedded fonts. Region annotations retain the source
file identity, slide number, and normalized geometry. PowerPoint comments and
logical Word or Excel selectors are unavailable.

The static renderer supports connectors, common preset shapes, and custom
paths. It approximates unsupported details and missing glyphs, but omits
objects it cannot draw, such as tables, charts, and SmartArt. The limitations
banner distinguishes approximations from omissions alongside font replacement
warnings, with slide numbers where applicable. Invalid packages, malformed
slide XML, and corrupt or unsupported embedded font containers fail preview.

Use [the frontend manifest](../moon.mod) for the current Office Viewer pin
and its renderer dependency. Stage the MTX decoder's MPL-2.0 license and
source notice with the viewer assets in both browser and packaged builds.

Keep [public fixtures](../../e2e/fixtures/office/) independently generated
and include their generator and provenance. Never commit private decks or
fonts extracted from them.
