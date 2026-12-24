///|
fn office_zoom_bounds(pdf : Bool) -> (Int32, Int32) {
  if pdf {
    (25, 400)
  } else {
    (10, 200)
  }
}

///|
fn State::office_paging(self : State, path : @common.Uri) -> (Int32, Int32)? {
  match self.docs.get(path) {
    Some({ state: TabOffice(document~, ..), .. }) if document.kind == PowerPoint &&
      document.item_count > 1 =>
      Some(
        (
          self.office_slides
          .get(path)
          .unwrap_or(1)
          .clamp(min=1, max=document.item_count),
          document.item_count,
        ),
      )
    Some({ state: TabPdf(document~, ..), .. }) =>
      document.pages.map(total => (document.page, total))
    _ => None
  }
}

///|
fn State::office_matches(
  self : State,
  locale : @i18n.Locale,
  pdf : (@common.Uri, PdfDocument, String)?,
) -> (String, Bool) {
  if self.office_query.is_blank() {
    return ("", false)
  }
  let (current, total, ready) = match pdf {
    Some((path, document, _)) => {
      guard document.search is Some(result) else {
        return (ui(locale, PdfSearching), false)
      }
      (
        result.0,
        result.1,
        document.status == PdfReady && !self.docs[path].stale,
      )
    }
    None => {
      let (current, total) = self.office_search_match.unwrap_or((0, 0))
      (current, total, true)
    }
  }
  ("\{current} / \{total}", ready && total > 0)
}

///|
/// Reserve the document header as soon as a supported file starts loading.
/// Password prompts, errors and review tabs keep their shared controls.
fn State::toolbar_document(self : State, ctx : Ctx) -> (@common.Uri, Doc)? {
  guard ctx.narrow &&
    !self.tree_open &&
    !review_toolbar_visible(self, ctx) &&
    ctx.active_file is Some(path) &&
    self.docs.get(path) is Some(doc) else {
    return None
  }
  match doc.state {
    TabLoading if @office_viewer.document_kind(doc.name) is Some(_) =>
      Some((path, doc))
    TabOffice(..) => Some((path, doc))
    TabPdf(document~, ..) if document.status is PdfLoading ||
      (document.status is PdfReady && !doc.stale) => Some((path, doc))
    _ => None
  }
}

///|
/// The shared viewer owns the bytes, selection, annotations and scroll state.
pub fn State::document_toolbar(
  self : State,
  ctx : Ctx,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
) -> Map[String, Json]? {
  guard self.toolbar_document(ctx) is Some((path, doc)) else { return None }
  let (version, warning) = match doc.state {
    TabLoading | TabPdf(document={ status: PdfLoading, .. }, ..) =>
      return Some({
        "file": Json::string(path.to_string()),
        "title": Json::string(doc.name),
        "loading": Json::boolean(true),
      })
    TabOffice(document~, sig~) => (sig, document.warning)
    TabPdf(document~, sig~) => ("\{sig}:\{document.generation}", "")
    _ => return None
  }
  guard active_office_surface(self, ctx) is Some(config) &&
    config.kind is Some(kind) else {
    return None
  }
  let pdf = active_pdf_document(self, ctx)
  let is_pdf = pdf is Some(_)
  let (minimum, maximum) = office_zoom_bounds(is_pdf)
  let zoom = config.zoom
  let (count, matches) = self.office_matches(locale, pdf)
  form.register_edit("query", value => OfficeSearchChanged(value))
  let paging : Json = if self.office_paging(path) is Some((page, total)) {
    let go = (value : String) => {
      if is_pdf {
        Msg::PdfPageChanged(value)
      } else {
        OfficeSlideChanged(value)
      }
    }
    form.register_edit("page", go)
    {
      "id": "page",
      "label": ui(
        locale,
        if is_pdf {
          PdfPageNumber
        } else {
          OfficeSlideNumber
        },
      ),
      "current": page,
      "total": total,
      "previous": form.control(
        "previous",
        ui(locale, if is_pdf { PdfPreviousPage } else { OfficePreviousSlide }),
        go((page - 1).to_string()),
        enabled=page > 1,
      ),
      "next": form.control(
        "next",
        ui(locale, if is_pdf { PdfNextPage } else { OfficeNextSlide }),
        go((page + 1).to_string()),
        enabled=page < total,
      ),
    }
  } else {
    Json::null()
  }
  let extra : Array[Json] = []
  if is_pdf {
    extra.push(form.control("fitPage", ui(locale, PdfFitPage), PdfFitPage))
    extra.push(form.control("rotate", ui(locale, PdfRotate), PdfRotated))
    extra.push(
      form.control("invert", ui(locale, PdfInvertColors), PdfInvertToggled),
    )
  } else if kind != PowerPoint {
    extra.push(
      form.control(
        "fonts",
        ui(
          locale,
          if self.office_prefer_system_fonts {
            OfficeBundledFonts
          } else {
            OfficeInstalledFonts
          },
        ),
        OfficeSystemFontsToggled,
      ),
    )
  }
  Some({
    "file": Json::string(path.to_string()),
    "version": Json::string(version),
    "title": Json::string(doc.name),
    "warning": if warning.is_empty() {
      Json::null()
    } else {
      Json::string(warning)
    },
    "paging": paging,
    "pages": if kind == Excel {
      Json::null()
    } else {
      form.control("pages", ui(locale, OfficePages), OfficePagesToggled)
    },
    "pagesOpen": Json::boolean(self.office_pages_open),
    "zoom": Json::number(zoom.to_double()),
    "zoomOut": form.control(
      "zoomOut",
      ui(locale, OfficeZoomOut),
      OfficeZoomChanged((zoom - 10).to_string()),
      enabled=zoom > minimum,
    ),
    "zoomIn": form.control(
      "zoomIn",
      ui(locale, OfficeZoomIn),
      OfficeZoomChanged((zoom + 10).to_string()),
      enabled=zoom < maximum,
    ),
    "reset": form.control(
      "reset",
      ui(locale, OfficeZoomReset),
      OfficeZoomChanged("100"),
    ),
    "fit": form.control(
      "fit",
      ui(locale, PdfFitWidth),
      if is_pdf {
        PdfFitWidth
      } else {
        OfficeFitWidth
      },
    ),
    "fitWidth": Json::boolean(
      office_zoom_preference(self, path, kind, narrow=ctx.narrow).fit_width,
    ),
    "search": {
      "id": "query",
      "label": ui(locale, OfficeFind),
      "value": self.office_query,
      "count": count,
      "previous": form.control(
        "previousMatch",
        ui(locale, PdfPreviousMatch),
        if is_pdf {
          PdfFind(true)
        } else {
          OfficeFind(true)
        },
        enabled=matches,
      ),
      "next": form.control(
        "nextMatch",
        ui(locale, PdfNextMatch),
        if is_pdf {
          PdfFind(false)
        } else {
          OfficeFind(false)
        },
        enabled=matches,
      ),
    },
    "extra": Json::array(extra),
  })
}
