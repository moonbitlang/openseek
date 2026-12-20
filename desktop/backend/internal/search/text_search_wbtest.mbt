///|
test "expand_text_search_view_globs roots ./ and .\\ entries" {
  debug_inspect(
    [
      expand_text_search_view_globs("./src"),
      expand_text_search_view_globs(".\\lib\\"),
      expand_text_search_view_globs("./docs/**"),
      expand_text_search_view_globs("./"),
    ],
    content=(
      #|[["src", "src/**"], ["lib", "lib/**"], ["docs/**"], []]
    ),
  )
}
