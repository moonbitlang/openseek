Choosing between prose, tables, charts, and diagrams, and selecting a diagram format.

# Choosing diagrams and charts in MoonBit 365

Use a diagram when it makes a branch, boundary, dependency, or message order easier to grasp than prose. Use an ordered list for a simple series of steps or a Markdown table for a few exact values. Honor an explicitly requested format or one required by the project.

Use KaTeX block math (`guide:diagrams/katex`) by default for explanatory diagrams. Its boxes and arrows can contain plain text or formulas and can show steps, decisions, or connections between components.

Use Mermaid, PlantUML, or Diago/D2 only when the task calls for a specific diagram type below or KaTeX cannot provide a required feature. A workflow or architecture question alone does not imply a specialized diagram type.

| Specific diagram type | Guide |
| --- | --- |
| State diagram with named states and transition events, or flowchart that requires automatic layout of branches and loops | `guide:diagrams/mermaid` |
| Sequence diagram with participant lifelines and ordered messages, or class diagram with type relationships | `guide:diagrams/plantuml` |
| Architecture or dependency diagram with nested component boundaries and links across them | `guide:diagrams/diago` (Diago / D2) |

For trends, comparisons, distributions, or correlation in numeric data, see `guide:diagrams/charts`. If readers need to change inputs or filters, use an interactive HTML artifact (`guide:artifacts`).

Read only the selected guide. In the MoonBit 365 transcript, use complete Markdown fences with the exact lowercase language names for Mermaid, Diago, and PlantUML. Incomplete or invalid diagram fences stay as source. Use `$$` delimiters instead for KaTeX block math. Neither form needs an external renderer or image file.

Show only the elements that matter to the question. Explain what the reader should take away instead of repeating the labels in prose.
