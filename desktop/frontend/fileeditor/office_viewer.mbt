// The Office surface is a document renderer owned by the file panel. Its
// markup is produced by office-viewer, while this package owns the surrounding
// OpenSeek layout and the after-render interaction lifecycle.

///|
const OfficeSurfaceId = "openseek-office-surface"

///|
const OfficeSlideListId = "openseek-office-slide-list"

///|
/// The XLSX renderer emits its own body/table rules and workbook style classes.
/// Scope its generated style blocks before either the view or interaction
/// commands mount them; application fonts and widgets stay owned by the host.
fn scope_excel_styles(surface_html : String) -> String {
  surface_html
  .replace(old="<style>", new="<style>@scope (#\{OfficeSurfaceId}) {\n")
  .replace(old="</style>", new="\n}</style>")
}

///|
fn empty_office_surface_config(state : State) -> @office_viewer.SurfaceConfig {
  {
    surface_id: OfficeSurfaceId,
    kind: None,
    document_file: "",
    surface_html: "",
    zoom: state.office_zoom,
    query: state.office_query,
    prefer_system_fonts: state.office_prefer_system_fonts,
  }
}

///|
fn office_surface_config(
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
) -> @office_viewer.SurfaceConfig {
  {
    surface_id: OfficeSurfaceId,
    kind: Some(document.kind),
    document_file: document.file,
    surface_html: document.surface_html,
    zoom: office_zoom_preference(state, path, document.kind).zoom,
    query: state.office_query,
    prefer_system_fonts: state.office_prefer_system_fonts,
  }
}

///|
fn office_pinch_command(
  dispatch : @cmd.Emit[Msg],
  config : @office_viewer.SurfaceConfig,
) -> @cmd.Cmd {
  let pdf = config.kind == Some(Pdf)
  let (min_zoom, max_zoom) = office_zoom_bounds(pdf)
  let pinch = @office_viewer.pinch_zoom_command(
    config,
    zoom => dispatch(OfficeZoomChanged(zoom.to_string())),
    min_zoom~,
    max_zoom~,
  )
  if pdf {
    @cmd.batch([cancel_office_fit(), pinch])
  } else {
    pinch
  }
}

///|
/// Install native cursor/range selection and the fixed-font visual policy
/// after Rabbita has inserted the rendered Office surface. The callback keeps
/// the JSON envelope in the file-editor message stream; the root owns the
/// conversation and decides how to attach it to a composer.
fn show_office_document(
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
  sig : String,
) -> @cmd.Cmd {
  let owner = ctx.owner
  let config = office_surface_config(state, path, document)
  @cmd.batch([
    cancel_office_fit(),
    @office_viewer.interactions_command(config, selection => {
      dispatch(
        OfficeSelectionChanged(
          owner~,
          epoch=state.surface_epoch(owner),
          path~,
          sig~,
          selection~,
        ),
      )
    }),
    @office_viewer.visual_command(config),
    office_pinch_command(dispatch, config),
    office_fit_command(dispatch, ctx, state, path, document),
    office_pages_command(state, config),
    office_slide_observer_command(dispatch, owner, state, path, document),
    office_search_command(dispatch, owner, state, path, 0, scroll=false),
  ])
}

///|
fn office_search_command(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  state : State,
  path : @common.Uri,
  index : Int32,
  scroll~ : Bool,
) -> @cmd.Cmd {
  let query = state.office_query
  if query.is_blank() {
    return @cmd.custom_cmd(
      _ => {
        ignore(
          @office_viewer.search_virtual_excel_surface(
            OfficeSurfaceId,
            "",
            0,
            scroll=false,
          ),
        )
        clear_office_search_current(OfficeSurfaceId)
      },
      kind=@cmd.after_render,
    )
  }
  let epoch = state.surface_epoch(owner)
  @cmd.custom_cmd(
    scheduler => {
      match
        @office_viewer.search_virtual_excel_surface(
          OfficeSurfaceId,
          query,
          index,
          scroll~,
        ) {
        Some((current, total)) =>
          scheduler.add(
            dispatch(
              OfficeSearchCounted(
                owner~,
                epoch~,
                path~,
                query~,
                current~,
                total~,
              ),
            ),
          )
        None =>
          office_search_navigate(OfficeSurfaceId, index, scroll, (
            current,
            total,
          ) => {
            scheduler.add(
              dispatch(
                OfficeSearchCounted(
                  owner~,
                  epoch~,
                  path~,
                  query~,
                  current~,
                  total~,
                ),
              ),
            )
          })
      }
    },
    kind=@cmd.after_render,
  )
}

///|
// language = javascript
extern "js" fn clear_office_search_current(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
  #|  for (const node of host.querySelectorAll(".office-search-current")) {
  #|    node.classList.remove("office-search-current");
  #|  }
  #|}

///|
// language = javascript
extern "js" fn office_search_navigate(
  surface_id : String,
  target_index : Int32,
  scroll : Bool,
  report : (Int32, Int32) -> Unit,
) -> Unit =
  #|(id, targetIndex, scroll, report) => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
  #|  for (const node of host.querySelectorAll(".office-search-current")) {
  #|    node.classList.remove("office-search-current");
  #|  }
  #|  const hits = Array.from(host.querySelectorAll(".office-search-hit"));
  #|  if (hits.length === 0) {
  #|    report(0, 0);
  #|    return;
  #|  }
  #|  const index = ((targetIndex % hits.length) + hits.length) % hits.length;
  #|  const hit = hits[index];
  #|  hit.classList.add("office-search-current");
  #|  if (scroll) {
  #|    const section = hit.closest("section[data-sheet]");
  #|    if (section && !section.classList.contains("is-active")) {
  #|      const sheet = section.getAttribute("data-sheet");
  #|      if (sheet !== null) {
  #|        for (const tab of host.querySelectorAll("[data-excel-sheet-tab]")) {
  #|          if (tab.getAttribute("data-excel-sheet-tab") === sheet) {
  #|            tab.click();
  #|            break;
  #|          }
  #|        }
  #|      }
  #|    }
  #|    if (!hit.closest("table.office-virtual-table")) {
  #|      hit.scrollIntoView({ block: "center", inline: "center" });
  #|    }
  #|  }
  #|  report(index + 1, hits.length);
  #|}

///|
/// Reapply embedded Office controls after a state-only toolbar update. The
/// surface HTML remains the same, so this avoids reparsing the package while
/// still updating zoom, search highlights, and the font preference.
fn refresh_office_visual(
  state : State,
  ctx : Ctx,
  dispatch : @cmd.Emit[Msg],
  refresh_pages~ : Bool = false,
) -> @cmd.Cmd {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return @cmd.none
  }
  match state.docs.get(path) {
    Some({ state: TabOffice(document~, ..), .. }) =>
      if refresh_pages {
        @cmd.batch([
          @office_viewer.visual_command(
            office_surface_config(state, path, document),
          ),
          office_fit_command(dispatch, ctx, state, path, document),
          refresh_office_pages(state, ctx),
        ])
      } else {
        @cmd.batch([
          @office_viewer.visual_command(
            office_surface_config(state, path, document),
          ),
          office_fit_command(dispatch, ctx, state, path, document),
        ])
      }
    Some({ state: TabPdf(..), .. }) =>
      @office_viewer.visual_command(pdf_surface_config(state, path))
    _ => @cmd.none
  }
}

///|
fn clear_office_surface() -> @cmd.Cmd {
  @cmd.batch([
    dispose_office_pages(),
    after_render_effect(() => dispose_office_slide_observer(OfficeSurfaceId)),
    after_render_effect(() => dispose_pdf_text_edit_overlay(OfficeSurfaceId)),
    @office_capture.cancel(OfficeSurfaceId),
    @pdf_capture.cancel(OfficeSurfaceId),
    hide_pdf_capture_feedback(),
    after_render_effect(() => dispose_office_feedback()),
    @office_viewer.dispose_interactions_command(OfficeSurfaceId),
    cancel_office_fit(),
  ])
}

///|
#derive(Eq)
pub struct OfficeZoomPreference {
  fit_width : Bool
  fit_page : Bool
  zoom : Int32
}

///|
fn office_zoom_preference(
  state : State,
  path : @common.Uri,
  kind : @office_viewer.DocumentKind,
  narrow~ : Bool = false,
) -> OfficeZoomPreference {
  state.office_zoom_preferences
  .get(path)
  .unwrap_or({ fit_width: narrow || kind != Excel, fit_page: false, zoom: 100, })
}

///|
fn office_fit_command(
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
) -> @cmd.Cmd {
  let owner = ctx.owner
  let epoch = state.surface_epoch(owner)
  @office_viewer.fit_width_command(
    OfficeSurfaceId,
    match document.kind {
      Word => Some(@office_viewer.Word)
      Excel => Some(@office_viewer.Excel)
      PowerPoint => Some(@office_viewer.PowerPoint)
      Pdf => None
    },
    zoom => dispatch(OfficeWidthFitted(owner, epoch, path, zoom)),
    enabled=office_zoom_preference(
        state,
        path,
        document.kind,
        narrow=ctx.narrow,
      ).fit_width,
  )
}

///|
fn cancel_office_fit() -> @cmd.Cmd {
  @office_viewer.fit_width_command(
    OfficeSurfaceId,
    None,
    _ => @cmd.none,
    enabled=false,
  )
}

///|
fn office_slide_observer_command(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
) -> @cmd.Cmd {
  if document.kind != PowerPoint {
    return after_render_effect(() => {
      dispose_office_slide_observer(OfficeSurfaceId)
    })
  }
  let epoch = state.surface_epoch(owner)
  @cmd.custom_cmd(
    scheduler => {
      observe_office_slide(OfficeSurfaceId, OfficeSlideListId, slide => {
        scheduler.add(
          dispatch(OfficeSlideReported(owner~, epoch~, path~, slide~)),
        )
      })
    },
    kind=@cmd.after_render,
  )
}

///|
// language = javascript
extern "js" fn scroll_office_slide(surface_id : String, slide : Int32) -> Unit =
  #|(id, slide) => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
  #|  const thumbs = host.__officeViewerPageThumbnails;
  #|  if (thumbs && typeof thumbs.navigate === "function") {
  #|    thumbs.navigate(slide);
  #|    return;
  #|  }
  #|  const target = host.querySelector(`.pptx-slide[data-page="${slide}"]`);
  #|  if (target) {
  #|    target.scrollIntoView({ behavior: "smooth", block: "start" });
  #|  }
  #|}

///|
// language = javascript
extern "js" fn observe_office_slide(
  surface_id : String,
  list_id : String,
  on_change : (Int32) -> Unit,
) -> Unit =
  #|(surfaceId, listId, onChange) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  if (!host) return;
  #|  if (typeof host.__openSeekSlideObserver === "function") {
  #|    host.__openSeekSlideObserver();
  #|  }
  #|  let last = 0;
  #|  let frame = 0;
  #|  const readSlide = () => {
  #|    const list = document.getElementById(listId);
  #|    const active = list?.querySelector('button[aria-current="page"]');
  #|    const fromThumb = active ? Number.parseInt(active.dataset.page || "", 10) : NaN;
  #|    if (Number.isInteger(fromThumb) && fromThumb >= 1) return fromThumb;
  #|    const slides = Array.from(host.querySelectorAll(".pptx-slide[data-page]"));
  #|    if (!slides.length) return 0;
  #|    const anchor = host.getBoundingClientRect().top + 24;
  #|    let best = 1;
  #|    let bestDistance = Infinity;
  #|    for (const slide of slides) {
  #|      const page = Number.parseInt(slide.dataset.page || "", 10);
  #|      if (!Number.isInteger(page) || page < 1) continue;
  #|      const distance = Math.abs(slide.getBoundingClientRect().top - anchor);
  #|      if (distance < bestDistance) {
  #|        bestDistance = distance;
  #|        best = page;
  #|      }
  #|    }
  #|    return best;
  #|  };
  #|  const sync = () => {
  #|    const current = readSlide();
  #|    if (current >= 1 && current !== last) {
  #|      last = current;
  #|      onChange(current);
  #|    }
  #|  };
  #|  const schedule = () => {
  #|    if (frame) return;
  #|    frame = requestAnimationFrame(() => {
  #|      frame = 0;
  #|      sync();
  #|    });
  #|  };
  #|  host.addEventListener("scroll", schedule, { passive: true });
  #|  const list = document.getElementById(listId);
  #|  let observer = null;
  #|  if (list && typeof MutationObserver === "function") {
  #|    observer = new MutationObserver(sync);
  #|    observer.observe(list, {
  #|      subtree: true,
  #|      childList: true,
  #|      attributes: true,
  #|      attributeFilter: ["aria-current"],
  #|    });
  #|  }
  #|  host.__openSeekSlideObserver = () => {
  #|    if (frame) cancelAnimationFrame(frame);
  #|    frame = 0;
  #|    host.removeEventListener("scroll", schedule);
  #|    if (observer) observer.disconnect();
  #|    delete host.__openSeekSlideObserver;
  #|  };
  #|  sync();
  #|}

///|
// language = javascript
extern "js" fn dispose_office_slide_observer(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (host && typeof host.__openSeekSlideObserver === "function") {
  #|    host.__openSeekSlideObserver();
  #|  }
  #|}
