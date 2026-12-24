///|
test "from_prompt strips leading pdf_manual_edits envelope before deriving session title" {
  let prompt =
    #|<pdf_manual_edits>
    #|The user manually modified text directly in the PDF preview panel:
    #|<pdf_edit pdf="deck.pdf" typst="deck.typ" page="1" original="Old" updated="New"/>
    #|</pdf_manual_edits>
    #|
    #|Add a conclusion slide
    #|With three takeaways
  assert_eq(@title.from_prompt(prompt), "Add a conclusion slide")
  assert_eq(@title.from_prompt("Plain title\nSecond line"), "Plain title")
}
