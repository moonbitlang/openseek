///|
#derive(Eq)
priv enum TestRoute {
  Home
  Issue(String)
}

///|
test "show, show_some, keyed, switch, and memo_html construct valid reactive subtrees" {
  let flag = @rabbita.Val::constant(true)
  let shown = @flow.show(
    when=flag,
    fallback=() => @rabbita.Val::constant(@html.span("off")),
    children=() => @rabbita.Val::constant(@html.span("on")),
  )
  let shown_no_fallback = @flow.show(when=flag, children=() => {
    @rabbita.Val::constant(@html.span("on"))
  })
  let memoized = @flow.memo_html(shown)
  ignore((shown_no_fallback, memoized, @flow.nothing))

  let opt : @rabbita.Val[String?] = @rabbita.Val::constant(Some("hello"))
  let some_no_key = @flow.show_some(
    value=opt,
    fallback=() => @rabbita.Val::constant(@html.span("empty")),
    children=v => v.map(s => @html.span(s)),
  )
  let some_keyed = @flow.show_some(value=opt, by=s => s, children=v => {
    v.map(s => @html.span(s))
  })
  ignore((some_no_key, some_keyed))

  let resettable = @flow.keyed(by=@rabbita.Val::constant("k1"), children=() => {
    @rabbita.Val::constant(@html.div("body"))
  })
  ignore(resettable)

  let home_route : @rabbita.Val[TestRoute] = @rabbita.Val::constant(Home)
  let route : @rabbita.Val[TestRoute] = @rabbita.Val::constant(Issue("42"))
  ignore(home_route)
  let switched = @flow.switch(
    value=route,
    by=r => {
      match r {
        Home => "home"
        Issue(_) => "issue"
      }
    },
    children=(init, cur) => {
      match init {
        Home => @rabbita.Val::constant(@html.p("home"))
        Issue(init_id) => {
          let id = cur.map(r => {
            match r {
              Issue(v) => v
              _ => init_id
            }
          })
          id.map(text => @html.p(text))
        }
      }
    },
  )
  ignore(switched)
}

///|
test "Sub equality and with_sub / with_subs composition" {
  assert_true(@flow.sub_none == @flow.sub_none)
  let s1 = @flow.sub(@sub.none)
  let s2 = @flow.sub(@sub.none)
  assert_true(s1 == s1)
  assert_true(s1 != @flow.sub_none)
  assert_true(s1 != s2)

  let sub_val = @rabbita.Val::constant(@flow.sub_none)
  let view = @flow.with_sub(sub_val, @rabbita.Val::constant(@html.div("ok")))
  let multi = @flow.with_subs([sub_val, @rabbita.Val::constant(s1)], view)
  ignore(multi)
}
