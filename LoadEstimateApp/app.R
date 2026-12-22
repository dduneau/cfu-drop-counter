## ======================================================================
##  Per-fly bacterial load from spot-plating counts
##  Companion app to the protocol.
##
##  Reads one layout file (which fly is in which well) and one or more
##  counts files (colonies per spot), estimates each fly's load by maximum
##  likelihood with loadEstimate(), and returns one row per fly.
##
##  The app stops at the per-fly table. The analyses that follow (time 0,
##  early proliferation, BLUD, SPBL) take that table as their input and
##  diverge from there, so they are kept in their own scripts.
##
##  Self-contained: nothing to install beside it.
##  To run:  shiny::runApp("path/to/this/folder")
## ======================================================================

APP_VERSION <- "0.9"

library(shiny)
library(DT)
library(dplyr)
library(ggplot2)

## ---- loadEstimate(), built in -----------------------------------------
##  loadEstimateOneSample() and loadEstimate() are copied verbatim from the
##  authors' utility file, so the app and the published analyses use the same
##  estimator. They are inlined here rather than sourced, so that app.R is one
##  self-contained file with nothing to put beside it. A different version can
##  still be loaded from the Files tab, and the app says which one is in use.
##
##  Two things to know when reading them.
##
##  1. loadEstimate() warns about samples with code == -2, but
##     loadEstimateOneSample() returns code = -1 on failure and code = 1 on
##     success. Nothing ever returns -2, so that warning never fires and a
##     test of code == -2 downstream is always empty. Failures are found by
##     load being NA, or by code == -1.
##
##  2. The NA filter at the top of loadEstimateOneSample() subsets cfu and
##     dilution but not volume, so a sample containing an NA count has its
##     volumes mis-aligned against its dilutions. Rows with a missing count
##     must be dropped before calling it. The app does this.

loadEstimateOneSample <- function (cfu, dilution, volume, maxCFU, ignoreAboveMaxCFU, logbase = NA)
{
    l <- !is.na(cfu)
    dilution <- dilution[l]
    cfu <- cfu[l]
    vdilution <- dilution * volume
    if (length(cfu) <= 0) {
        warning("No CFU counts to work with!")
        return(list(logload = NA, se.logload = NA, load = NA,
            se.load = NA, code = -1, sumCFU = 0, maxCFU = maxCFU,
            ignoreAboveMaxCFU = ignoreAboveMaxCFU))
    }
    if (length(cfu) != length(dilution)) {
        stop("cfu and dilution should have the same length")
    }
    if (any(cfu < 0)) {
        stop("CFU counts must be positive")
    }
    if (any(dilution <= 0)) {
        stop("Dilution factors must be strinctly positive")
    }
    if (any(dilution > 1)) {
        stop("Dilution cannot exceed one")
    }
    if (!is.na(maxCFU)) {
        belowMaxCFU <- cfu <= maxCFU
        cfu.below <- cfu[belowMaxCFU]
        vdilution.below <- vdilution[belowMaxCFU]
        n.below <- length(cfu.below)
    }
    else {
        belowMaxCFU <- is.finite(cfu)
        cfu.below <- cfu[belowMaxCFU]
        vdilution.below <- vdilution[belowMaxCFU]
        n.below <- length(cfu.below)
    }
    if (!is.na(maxCFU)) {
        aboveMaxCFU <- cfu > maxCFU
        vdilution.above <- vdilution[aboveMaxCFU]
        n.above <- length(vdilution.above)
    }
    else {
        aboveMaxCFU <- NULL
        vdilution.above <- NULL
        n.above <- 0
    }
    sum_cfu <- sum(cfu.below)
    sum_dil <- sum(vdilution.below)
    sum_cfulogdil <- sum(log(vdilution.below) * cfu.below)
    sum_logfact <- sum(lgamma(cfu.below + 1))
    sum_cfulogdil_logfact <- sum_cfulogdil - sum_logfact
    logload_firstguess <- log(sum_cfu/sum_dil)
    if (is.infinite(logload_firstguess))
        logload_firstguess <- 0
    dlogLik.ignoreAbove <- function(llambd) {
        lambd <- exp(llambd)
        dll <- -sum_dil + sum_cfu/lambd
        if (!is.na(maxCFU)) {
            for (dd in vdilution.below) {
                avg <- dd * lambd
                la <- dpois(maxCFU, lambda = avg, log = TRUE) -
                  ppois(maxCFU, lambda = avg, lower.tail = TRUE,
                    log.p = TRUE)
                dll <- dll + dd * exp(la)
            }
        }
        return(dll)
    }
    dlogLik.notIgnoreAbove <- function(llambd) {
        lambd <- exp(llambd)
        dll <- -sum_dil + sum_cfu/lambd
        if (!is.na(maxCFU)) {
            for (dd in vdilution.above) {
                avg <- dd * lambd
                la <- dpois(maxCFU, lambda = avg, log = TRUE) -
                  ppois(maxCFU, lambda = avg, lower.tail = FALSE,
                    log.p = TRUE)
                dll <- dll + dd * exp(la)
            }
        }
        return(dll)
    }
    bounds <- logload_firstguess + c(-5, 5)
    if (ignoreAboveMaxCFU) {
        opt <- try(uniroot(dlogLik.ignoreAbove, interval = bounds,
            extendInt = "downX"), silent = TRUE)
    }
    else {
        opt <- try(uniroot(dlogLik.notIgnoreAbove, interval = bounds,
            extendInt = "downX"), silent = TRUE)
    }
    if ("try-error" %in% class(opt) || is.na(opt$estim.prec)) {
        return(list(logload = NA, se.logload = NA, load = NA,
            se.load = NA, code = -1, sumCFU = sum_cfu, maxCFU = maxCFU,
            ignoreAboveMaxCFU = ignoreAboveMaxCFU))
    }
    est <- opt$root
    lambd <- exp(est)
    lambd2 <- lambd * lambd
    d2ll <- -sum_cfu/(lambd2)
    if (!is.na(maxCFU)) {
        if (ignoreAboveMaxCFU) {
            for (dd in vdilution.below) {
                avg <- lambd * dd
                lF <- ppois(maxCFU, lambda = avg, lower.tail = TRUE,
                  log.p = TRUE)
                lf <- dpois(maxCFU, lambda = avg, log = TRUE)
                f_F <- exp(lf - lF)
                d2ll <- d2ll + dd * dd * f_F * (f_F - 1 + maxCFU/avg)
            }
        }
        else {
            for (dd in vdilution.above) {
                avg <- lambd * dd
                lF <- ppois(maxCFU, lambda = avg, lower.tail = FALSE,
                  log.p = TRUE)
                lf <- dpois(maxCFU, lambda = avg, log = TRUE)
                f_F <- exp(lf - lF)
                d2ll <- d2ll - dd * dd * f_F * (f_F + (1 - maxCFU/avg))
            }
        }
    }
    d2ll <- d2ll * c(lambd2, 1)
    se <- ifelse(d2ll < 0, 1/sqrt(-d2ll), NA)
    if (!is.na(logbase) && logbase > 0) {
        sc <- log(logbase)
        est <- est/sc
        se[1] <- se[1]/sc
    }
    return(list(logload = est, se.logload = se[1], load = lambd,
        se.load = se[2], code = 1, sumCFU = sum_cfu, maxCFU = maxCFU,
        ignoreAboveMaxCFU = ignoreAboveMaxCFU))
}


loadEstimate <- function(cfu, dilution, volume = 5, sampleID = NULL,
                         maxCFU = 50, ignoreAboveMaxCFU = TRUE, logbase = NA) {
  if (is.null(sampleID)) {
    res <- loadEstimateOneSample(cfu, dilution, volume, maxCFU,
                                 ignoreAboveMaxCFU, logbase)
    return(res)
  }
  ld <- split(data.frame(CFU = cfu, Dilution = dilution, Volume = volume), sampleID)
  est <- try(sapply(ld, function(dtmp)
    with(dtmp, loadEstimateOneSample(CFU, Dilution, Volume, maxCFU,
                                     ignoreAboveMaxCFU, logbase))))
  res <- data.frame(sampleID = names(ld),
                    logload = as.numeric(est[1, ]),
                    se.logload = as.numeric(est[2, ]),
                    load = as.numeric(est[3, ]),
                    se.load = as.numeric(est[4, ]),
                    code = as.numeric(est[5, ]),
                    sumCFU = as.numeric(est[6, ]),
                    maxCFU = as.numeric(est[7, ]),
                    ignoreAboveMaxCFU = as.numeric(est[8, ]))
  l <- res$code == -2
  if (any(l)) {
    warning(paste("Could not estimate load for", sum(l),
                  "sample(s). Check samples with code=-2!"))
  }
  return(res)
}

## Load a loadEstimate() from a file, into an environment of its own so that a
## helper of the same name cannot shadow the built-in one, and so the two
## versions never become hard to tell apart. Warnings are left to behave as
## warnings: catching them would abandon the file half-read and then report
## that it defines nothing.
load_fn_file <- function(p) {
  env <- new.env(parent = globalenv())
  err <- tryCatch({ source(p, local = env); NULL },
                  error = function(e) paste("R could not run the file:",
                                            conditionMessage(e)))
  if (!is.null(err)) return(list(ok = FALSE, why = err))
  if (!exists("loadEstimate", envir = env, mode = "function", inherits = FALSE))
    return(list(ok = FALSE,
                why = "the file was read, but it defines no function called loadEstimate"))
  list(ok = TRUE, fn = get("loadEstimate", envir = env))
}

## ---- helpers ----------------------------------------------------------

## "A1", "A01", "a 1" all become "A1"; anything else becomes NA.
norm_well <- function(w) {
  w   <- toupper(trimws(as.character(w)))
  rw  <- substr(w, 1, 1)
  cl  <- suppressWarnings(as.integer(gsub("[^0-9]", "", w)))
  ok  <- grepl("^[A-P]", w) & !is.na(cl) & cl >= 1 & cl <= 24
  ifelse(ok, paste0(rw, cl), NA_character_)
}
well_row <- function(w) substr(w, 1, 1)
well_col <- function(w) suppressWarnings(as.integer(sub("^[A-P]", "", w)))

## Plate names are often spelled differently in the two files ("plate01"
## against "plate1"): matching on the number in the name reconciles them.
plate_key <- function(x, mode) {
  x <- trimws(as.character(x))
  if (identical(mode, "number")) {
    n <- suppressWarnings(as.integer(gsub("[^0-9]", "", x)))
    ifelse(is.na(n), x, as.character(n))
  } else x
}

guess_sep <- function(path) {
  l <- tryCatch(readLines(path, n = 5, warn = FALSE), error = function(e) character(0))
  if (!length(l)) return(";")
  n <- sapply(c(";" = ";", "," = ",", "\t" = "\t"),
              function(s) sum(lengths(regmatches(l, gregexpr(s, l, fixed = TRUE)))))
  names(n)[which.max(n)]
}

read_tab <- function(path, sep, dec) {
  read.table(path, header = TRUE, sep = sep, dec = dec,
             na.strings = c("", " ", ".", "NA", "na", "N/A"),
             stringsAsFactors = FALSE, quote = "\"",
             comment.char = "", fill = TRUE, check.names = TRUE)
}

## Counts that are too many to read are recorded as Inf, which loadEstimate()
## treats like any count above the ceiling.
parse_cfu <- function(x, markers) {
  x  <- trimws(as.character(x))
  mk <- unlist(strsplit(markers, "\\s*,\\s*"))
  mk <- mk[nzchar(mk)]
  many <- (tolower(x) %in% tolower(mk)) | grepl("^>", x)
  v <- suppressWarnings(as.numeric(x))
  v[many] <- Inf
  v
}

## Dilutions are entered as factors: 0 or 1 = undiluted, 5 = 1/5, 25 = 1/25.
## A negative factor is not a dilution, so those spots are dropped rather than
## silently read as undiluted. loadEstimate() requires a fraction in (0, 1] and
## stops on anything else, which would end the run for every fly, not one.
dil_fraction <- function(f)
  ifelse(is.na(f) | f < 0, NA_real_, ifelse(f <= 1, 1, 1 / f))

## How a spot is read, given the ceiling (NA = no ceiling).
cfu_class <- function(cfu, mx)
  ifelse(!is.finite(cfu), "too many",
         ifelse(!is.na(mx) & cfu > mx, "above the ceiling", "countable"))

fmt_n <- function(x) format(x, big.mark = ",", trim = TRUE)

note <- function(...) div(class = "text-muted", style = "font-size:90%;", ...)

`%||%` <- function(a, b) if (is.null(a)) b else a

## A column picker is "set" only when it names a real column.
got <- function(x) !is.null(x) && length(x) == 1 && !is.na(x) && nzchar(x) && x != "(none)"

## Likely names for each column, used both to preselect its picker and as the
## fallback when the picker does not exist yet.
COL_GUESS <- list(
  lay_well  = c("WELL", "Well", "well", "Position"),
  lay_id    = c("ID", "Sample_ID", "Fly", "Fly_ID", "SampleID"),
  lay_plate = c("Plate", "Plate.name", "PLATE", "plate"),
  cnt_well  = c("WELL", "Well", "well", "Position"),
  cnt_cfu   = c("CFU", "Prett", "PROVIDENCIA", "Colonies", "Count"),
  cnt_rep   = c("Replicate", "Rep", "replicate"),
  cnt_plate = c("Plate.name", "Plate", "PLATE", "plate"),
  cnt_vol   = c("Volume", "volume", "Vol"),
  cnt_dil   = c("Dilution", "dilution", "Dil"))

guess_col <- function(choices, id) {
  s <- intersect(COL_GUESS[[id]], choices)
  if (length(s)) s[1] else "(none)"
}

## The picker's value when it exists, the guess when it does not, and the guess
## again when it holds a column left over from a file that has been replaced.
col_sel <- function(input, id, choices) {
  v <- input[[id]]
  if (!is.null(v) && length(v) == 1 && v %in% c(choices, "(none)")) v
  else guess_col(choices, id)
}

## ---- UI ---------------------------------------------------------------

ui <- fluidPage(
  titlePanel(span("Per-fly bacterial load from spot-plating counts",
                  span(style = "font-size:55%; color:#888; font-weight:normal;",
                       paste0(" v", APP_VERSION)))),
  sidebarLayout(
    sidebarPanel(
      width = 4,

      h4("Files"),
      fileInput("layout_f", "Layout: one row per fly (and plate)", accept = c(".csv", ".txt", ".tsv")),
      fileInput("counts_f", "Counts: one row per spot (several files allowed)",
                multiple = TRUE, accept = c(".csv", ".txt", ".tsv")),
      fluidRow(
        column(6, selectInput("sep", "Separator",
                              c("Semicolon ;" = ";", "Comma ," = ",", "Tab" = "\t"), ";")),
        column(6, selectInput("dec", "Decimal mark", c("Point ." = ".", "Comma ," = ","), "."))
      ),
      note("Check the previews on the Files tab: if numbers arrive as text, the decimal mark is wrong."),
      hr(),

      h4("Plates and wells"),
      radioButtons("plate_src", "Plate name in the counts files",
                   c("A column in the file" = "col", "The file name" = "file"), "col"),
      conditionalPanel("input.plate_src == 'col'",
                       uiOutput("plate_col_ui")),
      radioButtons("plate_match", "Match plates between the two files",
                   c("Exactly" = "exact", "By the number in the name" = "number"), "exact"),
      radioButtons("layout_mode", "The layout file gives",
                   c("Plate and well" = "plate_well",
                     "Well only (same flies on every plate)" = "well"), "plate_well"),
      hr(),

      h4("Volume spotted"),
      radioButtons("vol_src", NULL,
                   c("A column in the counts file" = "col", "The same for every spot" = "fixed"), "fixed"),
      conditionalPanel("input.vol_src == 'col'", uiOutput("vol_col_ui")),
      conditionalPanel("input.vol_src == 'fixed'",
                       numericInput("vol_fixed", "µL per spot", 5, min = 0.1, step = 0.5)),
      hr(),

      h4("Estimation"),
      numericInput("homog", "Homogenate volume per fly (µL)", 250, min = 1),
      radioButtons("above", "Spots with more colonies than can be read",
                   c("Leave them out, and correct the rest for the ceiling" = "ignore",
                     "Keep them as counts known to exceed the ceiling" = "censor",
                     "No ceiling: use every finite count as it stands" = "none"), "censor"),
      conditionalPanel("input.above != 'none'",
                       numericInput("max_cfu", "Highest count still read reliably",
                                    30, min = 1)),
      note("The first two are different estimators, not a strict option and a ",
           "loose one. Leaving spots out conditions the counts that remain on ",
           "being at or below the ceiling (a right-truncated Poisson); keeping ",
           "them treats each as an observation known only to exceed it (a ",
           "censored Poisson), which uses every spot."),
      selectInput("logbase", "Log base", c("log2" = "2", "log10" = "10"), "10"),
      note("The protocol uses log10 for load at death and log2 for proliferation ",
           "and set point. The base rescales the numbers; it changes no fit."),
      hr(),
      actionButton("run", "Estimate loads", class = "btn-primary"),
      note("The table and both downloads are on the Per-fly loads tab.")
    ),

    mainPanel(
      width = 8,
      tabsetPanel(
        id = "tabs",

        tabPanel("1. Files",
                 br(),
                 uiOutput("fn_warn"),
                 uiOutput("counts_file_note"),
                 h5("Layout"), DTOutput("prev_layout"),
                 br(), h5("Counts files and the columns found in each"),
                 DTOutput("counts_files_tbl"),
                 br(), h5("Counts"), DTOutput("prev_counts"),
                 br(), uiOutput("col_pick"),
                 br(), uiOutput("layout_auto_note"),
                 uiOutput("plate_match_note")),

        tabPanel("2. Dilutions",
                 br(),
                 uiOutput("dil_auto_note"),
                 radioButtons("dil_mode", "Where the dilution of a spot comes from",
                              c("A column in the counts file" = "col",
                                "The row of the well (A, B, C ...)" = "row",
                                "The column of the well (1, 2, 3 ...)" = "wcol",
                                "The plate" = "plate"), "col", inline = FALSE),
                 conditionalPanel("input.dil_mode == 'col'", uiOutput("dil_col_ui")),
                 conditionalPanel("input.dil_mode != 'col'",
                                  fluidRow(
                                    column(3, numericInput("fill_start", "First", 1, min = 0)),
                                    column(3, numericInput("fill_step", "× each step", 5, min = 1)),
                                    column(3, br(), actionButton("fill", "Fill series")),
                                    column(3, br(), actionButton("clear", "Clear"))
                                  ),
                                  note("Dilution factors: 1 (or 0) undiluted, 5 = 1/5, 25 = 1/25. ",
                                       "Edit any cell by clicking it. Leave a cell empty to drop those spots."),
                                  br(),
                                  DTOutput("dil_tbl")),
                 br(), h5("Dilutions as they will be used"), DTOutput("dil_summary")),

        tabPanel("3. Checks",
                 br(),
                 uiOutput("check_head"),
                 uiOutput("renamed_note"),
                 h5("Plates"),           DTOutput("chk_plates"),
                 br(), h5("Wells holding more than one fly in the layout"),
                 note("A well holds one fly. More than one means the layout repeats a ",
                      "well, which would multiply that fly's spots, or drop flies when ",
                      "the layout gives the well alone."),
                 DTOutput("chk_laydup"),
                 br(), h5("Wells with colonies but no fly"), DTOutput("chk_orphan"),
                 br(), h5("The same spot recorded twice"),   DTOutput("chk_dupspot"),
                 br(), h5("The same dilution recorded twice for a fly"),
                 note("Ratio near 1: the dilution really was spotted twice, and both are ",
                      "observations of that fly. Ratio near the dilution step: one copy is ",
                      "the neighbouring dilution, and the counts file has the wrong label."),
                 DTOutput("chk_rep"),
                 radioButtons("dup_action", NULL,
                              c("Stop: I will correct the file" = "stop",
                                "Keep both (really spotted twice)" = "keep",
                                "Keep the first copy only" = "first"), "stop"),
                 br(), h5("Counts per dilution"), DTOutput("chk_series"),
                 br(), h5("Spots left out"), DTOutput("chk_drop")),

        tabPanel("4. Per-fly loads",
                 br(),
                 uiOutput("est_head"),
                 uiOutput("dl_row"),
                 DTOutput("tbl_fly"),
                 br(),
                 fluidRow(column(6, uiOutput("plot_group_ui"))),
                 plotOutput("plot_fly", height = "380px")),

        tabPanel("Help", br(), htmlOutput("help"))
      )
    )
  )
)

## ---- server -----------------------------------------------------------

server <- function(input, output, session) {

  ## -- separator guess from the first uploaded file ---------------------
  observeEvent(input$counts_f, {
    updateSelectInput(session, "sep", selected = guess_sep(input$counts_f$datapath[1]))
  })

  ## -- which loadEstimate() is in use -----------------------------------
  ## The built-in one, unless a file has been loaded to replace it.
  fn_user <- reactiveVal(NULL)
  fn_src  <- reactiveVal("built in")
  fn_why  <- reactiveVal(NULL)
  fn_use  <- reactive(fn_user() %||% loadEstimate)

  observeEvent(input$fn_f, {
    r <- load_fn_file(input$fn_f$datapath)
    if (isTRUE(r$ok)) {
      fn_user(r$fn); fn_src(input$fn_f$name); fn_why(NULL)
    } else {
      fn_why(r$why)
    }
  })

  observeEvent(input$fn_reset, {
    fn_user(NULL); fn_src("built in"); fn_why(NULL)
  })

  output$fn_warn <- renderUI({
    built <- identical(fn_src(), "built in")
    tagList(
      div(class = if (built) "alert alert-success" else "alert alert-warning",
          strong("loadEstimate(): "),
          if (built)
            "the version built into this app, copied verbatim from the authors' file."
          else tagList("loaded from ", code(fn_src()),
                       ", replacing the built-in version.")),
      if (!is.null(fn_why()))
        div(class = "alert alert-danger",
            strong("That file was not used. "), fn_why(),
            " The built-in version is still in place."),
      tags$details(
        tags$summary("Use a different loadEstimate.R"),
        br(),
        note("Only needed if your own version has moved on from the one here. ",
             "The file is run as R code, so load only your own. The version in ",
             "use is written into the settings export."),
        fileInput("fn_f", NULL, accept = c(".R", ".r"), width = "100%"),
        if (!built) actionButton("fn_reset", "Go back to the built-in version"))
    )
  })

  ## -- raw files --------------------------------------------------------
  layout_raw <- reactive({
    req(input$layout_f)
    read_tab(input$layout_f$datapath, input$sep, input$dec)
  })

  counts_list <- reactive({
    req(input$counts_f)
    fs <- input$counts_f
    lapply(seq_len(nrow(fs)), function(i) {
      d <- read_tab(fs$datapath[i], input$sep, input$dec)
      d$.file <- fs$name[i]
      d
    })
  })

  ## Several counts files are stacked, and a column missing from one of them is
  ## filled with nothing rather than refused. That is right for files that
  ## differ in an optional column, and wrong for a file that does not belong
  ## here at all, so each file is reported separately before they are stacked.
  counts_info <- reactive({
    ds <- counts_list()
    do.call(rbind, lapply(ds, function(d) {
      cc <- setdiff(names(d), ".file")
      data.frame(File = d$.file[1], Rows = nrow(d),
                 Well     = guess_col(cc, "cnt_well"),
                 Colonies = guess_col(cc, "cnt_cfu"),
                 Plate    = guess_col(cc, "cnt_plate"),
                 Dilution = guess_col(cc, "cnt_dil"),
                 stringsAsFactors = FALSE)
    }))
  })

  counts_raw <- reactive({
    ds <- counts_list()
    nm <- Reduce(union, lapply(ds, names))
    ds <- lapply(ds, function(d) { d[setdiff(nm, names(d))] <- NA; d[nm] })
    do.call(rbind, ds)
  })

  output$counts_files_tbl <- renderDT({
    datatable(counts_info(), rownames = FALSE, options = list(dom = "t"))
  })

  output$counts_file_note <- renderUI({
    ci   <- counts_info()
    nocf <- ci$File[!vapply(ci$Colonies, got, logical(1))]
    both <- intersect(ci$File, input$layout_f$name)
    if (!length(nocf) && !length(both)) return(NULL)
    tagList(
      if (length(nocf))
        div(class = "alert alert-danger",
            strong("No colony-count column in: "),
            paste(nocf, collapse = ", "), ". ",
            "Every counts file needs one. If that is the layout file chosen ",
            "here by mistake, remove it: loaded as counts, its rows arrive ",
            "with no plate, no dilution and no count, and then show up as ",
            "spots with no dilution and as the same well recorded many times."),
      if (length(both))
        div(class = "alert alert-warning",
            strong(paste(both, collapse = ", ")),
            " is loaded as both the layout and the counts.")
    )
  })

  output$prev_layout <- renderDT({
    datatable(head(layout_raw(), 5), rownames = FALSE,
              options = list(dom = "t", scrollX = TRUE))
  })
  output$prev_counts <- renderDT({
    datatable(head(counts_raw(), 5), rownames = FALSE,
              options = list(dom = "t", scrollX = TRUE))
  })

  ## -- column pickers ---------------------------------------------------
  pick <- function(id, label, choices)
    selectInput(id, label, c("(none)", choices), selected = guess_col(choices, id))

  output$col_pick <- renderUI({
    req(input$layout_f, input$counts_f)
    lc <- names(layout_raw()); cc <- setdiff(names(counts_raw()), ".file")
    tagList(
      h5("Which column is which"),
      fluidRow(
        column(4, pick("lay_well",  "Layout: well", lc)),
        column(4, pick("lay_id",    "Layout: fly ID", lc)),
        column(4, pick("lay_plate", "Layout: plate", lc))
      ),
      fluidRow(
        column(4, pick("cnt_well", "Counts: well", cc)),
        column(4, pick("cnt_cfu",  "Counts: colonies", cc)),
        column(4, pick("cnt_rep",  "Counts: replicate drop", cc))
      ),
      textInput("markers", "Counts that mean too many to read",
                "Inf, TNTC, lawn, confluent"),
      note("Any entry starting with \">\" is also read as too many to count.")
    )
  })

  output$plate_col_ui <- renderUI({
    req(input$counts_f)
    pick("cnt_plate", "Counts: plate", setdiff(names(counts_raw()), ".file"))
  })
  output$vol_col_ui <- renderUI({
    req(input$counts_f)
    pick("cnt_vol", "Counts: volume spotted", setdiff(names(counts_raw()), ".file"))
  })
  output$dil_col_ui <- renderUI({
    req(input$counts_f)
    pick("cnt_dil", "Counts: dilution factor", setdiff(names(counts_raw()), ".file"))
  })

  ## Shiny suspends an output that is not visible, so a picker inside a tab or
  ## a conditionalPanel the user has not opened is never created and its input
  ## stays NULL. Without this, loading the files and pressing the button leaves
  ## the per-fly tab blank, because the chain is waiting on a picker that does
  ## not exist. col_sel() covers the same gap from the other side.
  for (o in c("col_pick", "plate_col_ui", "vol_col_ui", "dil_col_ui"))
    outputOptions(output, o, suspendWhenHidden = FALSE)

  ## -- spots: one row per spot, before the dilution is attached ---------
  spots0 <- reactive({
    d  <- counts_raw()
    cc <- setdiff(names(d), ".file")
    wc <- col_sel(input, "cnt_well", cc)
    fc <- col_sel(input, "cnt_cfu",  cc)
    validate(need(got(wc), "No well column for the counts file. Set it on the Files tab."))
    validate(need(got(fc), "No colony-count column for the counts file. Set it on the Files tab."))
    pl <- if (input$plate_src == "file") d$.file else {
      pc <- col_sel(input, "cnt_plate", cc)
      validate(need(got(pc), paste(
        "No plate column for the counts file. Set it in the sidebar, or take",
        "the plate name from the file name instead.")))
      d[[pc]]
    }
    rc <- col_sel(input, "cnt_rep", cc)
    vc <- col_sel(input, "cnt_vol", cc)
    dc <- col_sel(input, "cnt_dil", cc)
    out <- data.frame(
      .file     = d$.file,
      plate_raw = as.character(pl),
      plate     = plate_key(pl, input$plate_match),
      WELL      = norm_well(d[[wc]]),
      CFU       = parse_cfu(d[[fc]], input$markers %||% "Inf"),
      stringsAsFactors = FALSE)
    out$Replicate <- if (got(rc)) as.character(d[[rc]]) else "1"
    out$Volume    <- if (input$vol_src == "col" && got(vc))
      suppressWarnings(as.numeric(d[[vc]])) else as.numeric(input$vol_fixed)
    out$dil_raw   <- if (got(dc)) suppressWarnings(as.numeric(d[[dc]])) else NA_real_
    out$row <- well_row(out$WELL)
    out$col <- well_col(out$WELL)
    out
  })

  ## Spot columns the layout must not collide with: the layout's own
  ## "Replicate" (the experimental replicate) is not the counts file's
  ## "Replicate" (which drop of a dilution), and silently merging the two
  ## would put the wrong thing in the model.
  SPOT_COLS <- c(".file", "plate_raw", "CFU", "Replicate", "Volume",
                 "row", "col", "dil_factor", "dil_frac", "dil_raw")

  ## If the counts file carries no dilution column, the default source cannot
  ## work. Move to the plate, which is the usual arrangement when the dilution
  ## is not recorded per spot, and say so on the tab rather than leaving the
  ## user to read an error.
  ## Set both ways, not just one: a counts file with a dilution column loaded
  ## after one without it must move the setting back, or the earlier file's
  ## choice sticks and the new file is read with the wrong dilution source.
  observeEvent(counts_raw(), {
    d  <- counts_raw()
    cc <- setdiff(names(d), ".file")
    if (got(guess_col(cc, "cnt_dil"))) {
      updateRadioButtons(session, "dil_mode", selected = "col")
      return()
    }
    pv <- if (identical(input$plate_src, "file")) d$.file else {
      pc <- col_sel(input, "cnt_plate", cc)
      if (got(pc)) d[[pc]] else character(0)
    }
    if (length(unique(pv)) > 1)
      updateRadioButtons(session, "dil_mode", selected = "plate")
  })

  ## Describes the present state rather than what was set when the file loaded,
  ## so it cannot go stale once a setting is changed by hand.
  output$dil_auto_note <- renderUI({
    req(input$counts_f)
    cc <- setdiff(names(counts_raw()), ".file")
    if (got(col_sel(input, "cnt_dil", cc)) || !identical(input$dil_mode, "col"))
      return(NULL)
    div(class = "alert alert-warning",
        "The counts file has no dilution column, so the dilution cannot be ",
        "taken from one. Choose the row of the well, the column of the well ",
        "or the plate below.")
  })

  ## -- the keys the dilution mapping needs ------------------------------
  ## An observer builds the mapping from these, and an observer that meets a
  ## validate() raises it as an error rather than passing it to an output, so
  ## an incomplete setup has to come back as no keys rather than as a failure.
  dil_keys <- reactive({
    s <- tryCatch(spots0(), error = function(e) NULL)
    if (is.null(s) || !nrow(s)) return(character(0))
    k <- switch(input$dil_mode,
                row   = s$row,
                wcol  = as.character(s$col),
                plate = s$plate_raw,
                character(0))
    k <- unique(k[!is.na(k)])
    if (identical(input$dil_mode, "wcol")) k[order(as.integer(k))] else sort(k)
  })

  dil_map <- reactiveVal(NULL)

  observeEvent(dil_keys(), {
    k <- dil_keys()
    old <- dil_map()
    v <- rep(NA_real_, length(k))
    if (!is.null(old)) v <- old$Dilution_factor[match(k, old$Key)]
    dil_map(data.frame(Key = k, Dilution_factor = v, stringsAsFactors = FALSE))
  }, ignoreNULL = FALSE)

  observeEvent(input$fill, {
    d <- dil_map(); req(d, nrow(d) > 0)
    d$Dilution_factor <- input$fill_start * input$fill_step^(seq_len(nrow(d)) - 1)
    dil_map(d)
  })
  observeEvent(input$clear, {
    d <- dil_map(); req(d)
    d$Dilution_factor <- NA_real_
    dil_map(d)
  })

  output$dil_tbl <- renderDT({
    dil_keys()                              # re-render only when the keys change
    d <- isolate(dil_map())
    req(!is.null(d))
    req(nrow(d) > 0)
    datatable(d, rownames = FALSE,
              editable = list(target = "cell", disable = list(columns = 0)),
              options = list(dom = "t", pageLength = 50))
  })

  observeEvent(input$dil_tbl_cell_edit, {
    info <- input$dil_tbl_cell_edit
    d <- dil_map(); req(d)
    j <- info$col + 1                       # rownames = FALSE: col is 0-based
    if (j >= 1 && j <= ncol(d) && info$row >= 1 && info$row <= nrow(d))
      d[info$row, j] <- suppressWarnings(as.numeric(info$value))
    dil_map(d)
  })

  ## -- spots with their dilution ----------------------------------------
  spots <- reactive({
    s <- spots0()
    if (input$dil_mode == "col") {
      validate(need(any(!is.na(s$dil_raw)), paste(
        "No dilution column found in the counts file. Choose one on the",
        "Dilutions tab, or take the dilution from the well row, the well",
        "column or the plate instead.")))
      s$dil_factor <- s$dil_raw
    } else {
      m <- dil_map()
      validate(need(!is.null(m) && nrow(m) > 0,
                    "No dilutions to map yet. Open the Dilutions tab."))
      validate(need(any(!is.na(m$Dilution_factor)), paste(
        "No dilution factor has been set. On the Dilutions tab, type one",
        "against each key or fill a series.")))
      k <- switch(input$dil_mode, row = s$row, wcol = as.character(s$col), plate = s$plate_raw)
      s$dil_factor <- m$Dilution_factor[match(k, m$Key)]
    }
    s$dil_frac <- dil_fraction(s$dil_factor)
    s
  })

  output$dil_summary <- renderDT({
    s <- spots()
    d <- s %>%
      mutate(Dilution = ifelse(is.na(dil_factor), "not set",
                               ifelse(dil_factor <= 1, "undiluted",
                                      paste0("1/", dil_factor)))) %>%
      group_by(Dilution) %>%
      summarise(Spots = n(), Plates = n_distinct(plate_raw),
                `Fraction used` = ifelse(all(is.na(dil_frac)), NA, signif(first(dil_frac), 3)),
                .groups = "drop") %>%
      arrange(desc(`Fraction used`))
    datatable(d, rownames = FALSE, options = list(dom = "t"))
  })

  ## A layout with no plate column is one row per fly, the same flies sitting
  ## in the same wells on every plate. That is the usual arrangement when the
  ## dilution is per plate, so take it as the default rather than failing.
  observeEvent(layout_raw(), {
    updateRadioButtons(session, "layout_mode",
      selected = if (got(guess_col(names(layout_raw()), "lay_plate")))
                   "plate_well" else "well")
  })

  ## Plate names are often spelled differently in the two files ("plate01"
  ## against "plate1"). Count how many plates the two files share under each
  ## way of matching, so the choice is made from the files rather than guessed,
  ## and so a complete failure to match is visible rather than appearing as an
  ## empty result.
  plate_match_counts <- reactive({
    req(input$layout_f, input$counts_f)
    if (!identical(input$layout_mode, "plate_well")) return(NULL)
    l    <- layout_raw(); pc_l <- col_sel(input, "lay_plate", names(l))
    if (!got(pc_l)) return(NULL)
    d    <- counts_raw(); cc <- setdiff(names(d), ".file")
    pv_c <- if (identical(input$plate_src, "file")) d$.file else {
      pc <- col_sel(input, "cnt_plate", cc)
      if (!got(pc)) return(NULL)
      d[[pc]]
    }
    vapply(c(exact = "exact", number = "number"), function(m)
      length(intersect(unique(plate_key(l[[pc_l]], m)),
                       unique(plate_key(pv_c, m)))), integer(1))
  })

  observeEvent(plate_match_counts(), {
    n <- plate_match_counts(); req(n)
    updateRadioButtons(session, "plate_match",
      selected = if (n[["number"]] > n[["exact"]]) "number" else "exact")
  })

  output$plate_match_note <- renderUI({
    n <- plate_match_counts()
    if (is.null(n)) return(NULL)
    if (n[["exact"]] == 0 && n[["number"]] == 0)
      div(class = "alert alert-danger",
          "No plate named in the layout matches any plate in the counts, ",
          "under either way of matching. Nothing will join. The Plates table ",
          "on the Checks tab lists the names on each side.")
    else if (n[["number"]] > n[["exact"]])
      div(class = "alert alert-info",
          sprintf(paste("The two files spell plate names differently: %d match",
                        "exactly and %d match on the number in the name, so the",
                        "number is used."), n[["exact"]], n[["number"]]))
    else NULL
  })

  output$layout_auto_note <- renderUI({
    req(input$layout_f)
    if (got(col_sel(input, "lay_plate", names(layout_raw())))) return(NULL)
    if (identical(input$layout_mode, "well"))
      div(class = "alert alert-info",
          "The layout file names no plate, so it is read as one row per fly, ",
          "with the same flies in the same wells on every plate. Change this ",
          "in the sidebar if the plates hold different flies.")
    else
      div(class = "alert alert-warning",
          "The layout file names no plate, but the sidebar says it gives plate ",
          "and well. Either pick a plate column above, or set the layout to ",
          "give the well only.")
  })

  ## -- layout keyed -----------------------------------------------------
  lay <- reactive({
    d  <- layout_raw()
    lc <- names(d)
    wc <- col_sel(input, "lay_well", lc)
    ic <- col_sel(input, "lay_id",   lc)
    validate(need(got(wc), "No well column for the layout file. Set it on the Files tab."))
    validate(need(got(ic), "No fly-identifier column for the layout file. Set it on the Files tab."))
    pc <- if (identical(input$layout_mode, "plate_well")) {
      p <- col_sel(input, "lay_plate", lc)
      validate(need(got(p), paste(
        "No plate column for the layout file. Set it on the Files tab, or say",
        "the layout gives the well only.")))
      p
    } else NA_character_

    ## The chosen well, identifier and plate columns are carried below as WELL,
    ## .ID and plate, so the originals are dropped here. Keeping them would put
    ## a second ID column in the output whenever the layout's own column is
    ## already called ID, and would show each fly's first plate as though it
    ## were its only one.
    out <- d[, setdiff(lc, c(wc, ic, if (got(pc)) pc)), drop = FALSE]

    ## Rename any remaining layout column whose name is also a spot column, so
    ## the two are never merged by the join.
    clash <- intersect(names(out), SPOT_COLS)
    if (length(clash)) names(out)[match(clash, names(out))] <- paste0(clash, "_layout")

    out$WELL <- norm_well(d[[wc]])
    out$.ID  <- as.character(d[[ic]])
    if (got(pc)) {
      out$plate      <- plate_key(d[[pc]], input$plate_match)
      out$.plate_raw <- as.character(d[[pc]])   # for the Plates table only
    }
    out
  })

  lay_renamed <- reactive({
    req(input$layout_f)
    intersect(names(layout_raw()), SPOT_COLS)
  })

  output$renamed_note <- renderUI({
    r <- lay_renamed()
    if (!length(r)) return(NULL)
    div(class = "alert alert-info",
        "Layout column(s) ", strong(paste(r, collapse = ", ")),
        " share a name with a counts column and appear in the output as ",
        strong(paste0(r, "_layout", collapse = ", ")),
        ". The counts file's own column keeps the plain name.")
  })

  ## -- merged: one row per spot, with its fly ---------------------------
  merged <- reactive({
    s <- spots(); l <- lay()
    meta <- setdiff(names(l), c("WELL", "plate", ".ID", ".plate_raw"))
    if (input$layout_mode == "plate_well") {
      inner_join(l[, c("plate", "WELL", ".ID", meta)], s, by = c("plate", "WELL"))
    } else {
      lw <- l[!duplicated(l$WELL), c("WELL", ".ID", meta)]
      inner_join(lw, s, by = "WELL")
    }
  })

  ## NA means no ceiling, which loadEstimate() accepts as maxCFU = NA.
  ceil <- reactive(if (identical(input$above, "none")) NA_real_
                   else as.numeric(input$max_cfu))

  ## -- checks -----------------------------------------------------------
  checks <- reactive({
    s <- spots(); l <- lay(); m <- merged()

    ## Matching on the number in the name can map two different plates onto
    ## one key ("agar1" and "bgar1" both become "1"), which merges their spots
    ## without saying so. Listing every raw name per key makes that visible.
    pl <- full_join(
      s %>% group_by(plate) %>%
        summarise(`Spots in counts` = n(),
                  `Names in counts` = paste(sort(unique(plate_raw)), collapse = ", "),
                  n_raw = n_distinct(plate_raw), .groups = "drop"),
      if (input$layout_mode == "plate_well")
        l %>% group_by(plate) %>%
          summarise(`Flies in layout` = n_distinct(.ID),
                    `Names in layout` = paste(sort(unique(.plate_raw)), collapse = ", "),
                    .groups = "drop")
      else data.frame(plate = character(0), `Flies in layout` = integer(0),
                      `Names in layout` = character(0), check.names = FALSE),
      by = "plate") %>%
      mutate(Matched = ifelse(is.na(`Spots in counts`) | is.na(`Flies in layout`), "NO", "yes"))
    if (input$layout_mode == "well") pl$Matched <- "n/a (well only)"
    collisions <- sum(pl$n_raw > 1, na.rm = TRUE)
    pl$n_raw <- NULL
    ## A blank key means the plate column was empty on those rows, which is
    ## worth naming rather than showing as a gap in the table.
    pl$plate[is.na(pl$plate)] <- "(no plate name)"

    key <- if (input$layout_mode == "plate_well") c("plate", "WELL") else "WELL"
    lk  <- if (input$layout_mode == "plate_well") l[, c("plate", "WELL")] else l["WELL"]
    orph <- s %>% filter(!is.na(CFU), CFU > 0) %>% anti_join(unique(lk), by = key) %>%
      count(plate_raw, name = "Spots with colonies") %>% rename(Plate = plate_raw)

    dup <- s %>% count(plate_raw, WELL, Replicate, name = "n") %>% filter(n > 1) %>%
      rename(Plate = plate_raw, Times = n)

    mm <- m %>% arrange(plate, WELL) %>%
      group_by(.ID, dil_factor, Replicate) %>% mutate(copy = row_number(), n_copy = n()) %>%
      ungroup()
    rep_tab <- NULL
    if (any(mm$n_copy > 1)) {
      a <- mm %>% filter(n_copy > 1, copy <= 2, is.finite(CFU)) %>%
        group_by(plate_raw, dil_factor, Replicate, copy) %>%
        summarise(spots = n(), colonies = sum(CFU), .groups = "drop")
      c1 <- a %>% filter(copy == 1) %>% select(-copy) %>%
        rename(Plate1 = plate_raw, spots1 = spots, colonies1 = colonies)
      c2 <- a %>% filter(copy == 2) %>% select(-copy) %>%
        rename(Plate2 = plate_raw, spots2 = spots, colonies2 = colonies)
      rep_tab <- left_join(c1, c2, by = c("dil_factor", "Replicate")) %>%
        mutate(Ratio = round(colonies1 / colonies2, 2)) %>%
        rename(Dilution = dil_factor)
    }

    ser <- m %>%
      mutate(state = cfu_class(CFU, ceil())) %>%
      group_by(Dilution = dil_factor) %>%
      summarise(Spots = n(),
                Countable = sum(state == "countable"),
                `Above ceiling` = sum(state == "above the ceiling"),
                `Too many` = sum(state == "too many"),
                `Median countable` = suppressWarnings(
                  median(CFU[state == "countable" & CFU > 0], na.rm = TRUE)),
                .groups = "drop") %>%
      arrange(Dilution)

    drop <- data.frame(
      Reason = c("Well could not be read", "No dilution set", "No volume",
                 "Colony count missing", "Spot in a well with no fly"),
      Spots  = c(sum(is.na(s$WELL)), sum(is.na(s$dil_frac)),
                 sum(is.na(s$Volume)), sum(is.na(s$CFU)),
                 max(0, nrow(s) - nrow(m))),
      stringsAsFactors = FALSE)

    ## One well must hold one fly, or the join silently multiplies the spots.
    laydup <- if (input$layout_mode == "plate_well")
      l %>% count(plate, WELL, name = "Flies") %>% filter(Flies > 1) else
        l %>% count(WELL, name = "Flies") %>% filter(Flies > 1)

    ## A factor between 0 and 1 is almost certainly a fraction typed in the
    ## factor column: 0.2 would be read as undiluted and the load for those
    ## spots would come out five times too low.
    frac_like <- sort(unique(na.omit(s$dil_factor[s$dil_factor > 0 & s$dil_factor < 1])))

    list(plates = pl, orphans = orph, dupspot = dup, rep = rep_tab,
         series = ser, drop = drop, laydup = laydup, frac_like = frac_like,
         collisions = collisions, merged_marked = mm)
  })

  ## Seven tables share this tab, and each would print the same validation
  ## message on top of the others. check_head says it once; the rest go blank.
  checks_ok <- reactive(tryCatch(checks(), error = function(e) NULL))
  chk_tbl <- function(what, dom = "tp") {
    force(what); force(dom)
    renderDT({
      ch <- checks_ok(); req(ch)
      datatable(ch[[what]], rownames = FALSE, options = list(dom = dom))
    })
  }
  output$chk_plates  <- chk_tbl("plates")
  output$chk_laydup  <- chk_tbl("laydup")
  output$chk_orphan  <- chk_tbl("orphans")
  output$chk_dupspot <- chk_tbl("dupspot")
  output$chk_series  <- chk_tbl("series")
  output$chk_drop    <- chk_tbl("drop", "t")
  output$chk_rep     <- renderDT({
    ch <- checks_ok(); req(ch)
    r <- ch$rep
    if (is.null(r) || !nrow(r))
      return(datatable(data.frame(Result = "No dilution is recorded twice."),
                       rownames = FALSE, options = list(dom = "t")))
    datatable(r, rownames = FALSE, options = list(dom = "tp"))
  })

  output$check_head <- renderUI({
    ch <- checks()
    bad <- c(
      if (nrow(ch$dupspot))                     "the same spot is recorded twice",
      if (nrow(ch$laydup))                      "a well holds more than one fly in the layout",
      if (ch$collisions > 0)
        paste(ch$collisions, "plate name(s) in the counts collapse onto one",
              "key, merging plates that are not the same; match plates exactly"),
      if (nrow(ch$orphans))                     "some wells hold colonies but no fly",
      if (!is.null(ch$rep) && nrow(ch$rep) &&
          input$dup_action == "stop")           "a dilution is recorded twice for some flies",
      if (length(ch$frac_like))
        paste0("dilution factor(s) ", paste(ch$frac_like, collapse = ", "),
               " are between 0 and 1, so they look like fractions rather than ",
               "factors and would be read as undiluted"),
      if (any(is.na(spots()$dil_frac)))         "some spots have no dilution")
    if (!length(bad))
      return(div(class = "alert alert-success",
                 sprintf("%s spots over %s flies, nothing flagged.",
                         fmt_n(nrow(merged())), fmt_n(n_distinct(merged()$.ID)))))
    div(class = "alert alert-warning",
        strong("Resolve before estimating: "), paste(bad, collapse = "; "), ".")
  })

  ## -- estimation -------------------------------------------------------
  ## Show the result as soon as it is asked for: the per-fly tab is hidden
  ## while the button is pressed, so without this the button appears to do
  ## nothing until the tab is opened by hand.
  observeEvent(input$run,
               updateTabsetPanel(session, "tabs", selected = "4. Per-fly loads"))

  est <- eventReactive(input$run, {
    ch <- checks()
    validate(need(nrow(ch$dupspot) == 0,
                  "The same spot is recorded twice; see the Checks tab."))
    validate(need(is.null(ch$rep) || !nrow(ch$rep) || input$dup_action != "stop",
                  "A dilution is recorded twice for some flies; decide on the Checks tab."))

    m <- ch$merged_marked
    if (!is.null(ch$rep) && nrow(ch$rep) && input$dup_action == "first")
      m <- filter(m, copy == 1)

    base <- as.numeric(input$logbase)
    d <- m %>% filter(!is.na(CFU), !is.na(dil_frac), !is.na(Volume))

    validate(need(nrow(d) > 0, "No spot has a count, a dilution and a volume."))

    ## loadEstimate() runs every fly inside one sapply(), and a single fly that
    ## makes loadEstimateOneSample() stop() ends the whole run, not that fly.
    ## These are the three conditions it stops on.
    validate(need(all(d$CFU >= 0),
                  "Some colony counts are negative."))
    validate(need(all(d$dil_frac > 0 & d$dil_frac <= 1),
                  "Some dilutions are outside (0, 1] once converted from factors."))
    validate(need(all(is.finite(d$Volume) & d$Volume > 0),
                  "Some volumes are not a positive number."))

    estimate_load <- fn_use()
    e <- withProgress(message = "Estimating", value = 0.4,
      tryCatch(as.data.frame(estimate_load(
        cfu = d$CFU, dilution = d$dil_frac, volume = d$Volume,
        sampleID = as.character(d$.ID),
        maxCFU = ceil(),
        ignoreAboveMaxCFU = identical(input$above, "ignore"),
        logbase = base)), error = function(err) err))
    ## need() evaluates its message whatever the condition, so the message must
    ## be built only once there is an error to describe.
    if (inherits(e, "condition"))
      validate(need(FALSE, paste0(
        "loadEstimate() did not return a table: ", conditionMessage(e),
        ". It runs every fly in one call, so one fly it refuses ends the run ",
        "for all of them.")))
    names(e)[names(e) == "sampleID"] <- ".ID"
    e$.ID <- as.character(e$.ID)
    keep <- intersect(c(".ID", "load", "logload", "se.logload", "sumCFU", "code"), names(e))
    e <- e[, keep, drop = FALSE]
    ## loadEstimate() versions differ in what they return; fill the gaps so the
    ## table has the same columns whichever one is in use.
    for (cl in c("load", "se.logload")) if (!cl %in% names(e)) e[[cl]] <- NA_real_

    mx <- ceil()
    per_fly <- d %>%
      mutate(.state = cfu_class(CFU, mx)) %>%
      group_by(.ID) %>%
      summarise(Spots         = n(),
                Countable     = sum(.state == "countable"),
                Above_ceiling = sum(.state == "above the ceiling"),
                Too_many      = sum(.state == "too many"),
                Total_CFU     = sum(CFU[is.finite(CFU)]),
                LOD_per_fly   = input$homog / sum(dil_frac * Volume),
                .groups = "drop")

    meta <- d %>% select(-any_of(c("plate", "plate_raw", "WELL", "CFU", "Replicate",
                                   "Volume", "dil_factor", "dil_frac", "dil_raw",
                                   "row", "col", ".file", ".plate_raw",
                                   "copy", "n_copy"))) %>%
      distinct(.ID, .keep_all = TRUE)

    out <- meta %>%
      left_join(per_fly, by = ".ID") %>%
      left_join(e, by = ".ID") %>%
      mutate(CFU_per_fly = load * input$homog,
             log_CFU_per_fly = log(CFU_per_fly, base = base),
             se_log = se.logload,
             ## A fly with no countable spot is not undetected: its load is
             ## above what the dilutions used can resolve. Only a fly whose
             ## spots were all countable and all empty is undetected.
             Status = ifelse(!is.na(CFU_per_fly), "Detected",
                      ifelse(Countable == 0, "Above the dilutions used",
                      ifelse(Total_CFU == 0, "Not detected",
                             "Estimation failed"))))
    names(out)[names(out) == ".ID"] <- "ID"
    names(out)[names(out) == "log_CFU_per_fly"] <-
      paste0("log", input$logbase, "_CFU_per_fly")
    ## Last resort: a duplicated name here would reach the table, the plot and
    ## the download, and each would fail differently.
    names(out) <- make.unique(names(out))
    out
  })

  output$est_head <- renderUI({
    e  <- est()
    tb <- table(factor(e$Status,
                       levels = c("Detected", "Not detected",
                                  "Above the dilutions used", "Estimation failed")))
    tb <- tb[tb > 0]
    div(class = "alert alert-info",
        sprintf("%s flies: %s. Loads reported in log%s; change the base under ",
                fmt_n(nrow(e)),
                paste(sprintf("%s %s", fmt_n(as.integer(tb)), tolower(names(tb))),
                      collapse = ", "),
                input$logbase),
        strong("Estimation"), " in the sidebar and press ",
        strong("Estimate loads"), " again.")
  })

  ## Four outputs share this tab, and each would print the same validation
  ## message, overlapping. est_head shows it; the rest go quietly blank.
  est_ok <- reactive(tryCatch(est(), error = function(e) NULL))

  ## The downloads belong beside the table they write, not at the foot of a
  ## sidebar that has to be scrolled past to reach them.
  output$dl_row <- renderUI({
    req(est_ok())
    tagList(
      downloadButton("dl_fly", "Per-fly table (.csv)"),
      downloadButton("dl_log", "Settings and checks (.txt)"),
      note("The .csv is written with the separator and decimal mark set in the ",
           "sidebar, so it reads back with the same read.table() settings as ",
           "the input files.")
    )
  })

  output$tbl_fly <- renderDT({
    e <- est_ok(); req(e)
    num <- names(e)[sapply(e, is.numeric)]
    dt  <- datatable(e, rownames = FALSE, filter = "top",
                     options = list(pageLength = 10, scrollX = TRUE))
    if (length(num)) dt <- formatSignif(dt, num, 4)
    dt
  })

  output$plot_group_ui <- renderUI({
    e <- est_ok(); req(e)
    cand <- names(e)[sapply(e, function(x) is.character(x) || is.factor(x))]
    cand <- setdiff(cand, c("ID", "Status"))
    selectInput("plot_group", "Group the plot by", c("(nothing)", cand),
                selected = if (length(cand)) cand[1] else "(nothing)")
  })

  output$plot_fly <- renderPlot({
    e0 <- est_ok(); req(e0)
    base <- as.numeric(input$logbase)
    ## Build the three columns the plot needs rather than handing ggplot the
    ## whole table, so nothing in the table's shape can break the figure.
    ## A fly above the dilutions used is high, not low, so it has no place on
    ## this scale: only a detected load and an undetected fly's own limit do.
    val <- ifelse(e0$Status == "Detected", e0$CFU_per_fly,
           ifelse(e0$Status == "Not detected", e0$LOD_per_fly, NA_real_))
    grp <- if (got(input$plot_group) && input$plot_group %in% names(e0))
             as.character(e0[[input$plot_group]]) else rep("all flies", nrow(e0))
    pd  <- data.frame(x = grp, y = suppressWarnings(log(val, base = base)),
                      Status = e0$Status, stringsAsFactors = FALSE)
    off <- sum(!is.finite(pd$y))
    pd  <- pd[is.finite(pd$y), , drop = FALSE]
    validate(need(nrow(pd) > 0, "Nothing to plot."))
    ggplot(pd, aes(x = x, y = y, shape = Status)) +
      geom_jitter(width = 0.15, height = 0, alpha = 0.7, size = 2) +
      scale_shape_manual(values = c("Detected" = 16, "Not detected" = 1), name = NULL) +
      labs(x = NULL,
           y = sprintf("log%s CFU per fly", input$logbase),
           caption = paste0(
             "Flies with no colonies are shown at their own detection limit.",
             if (off > 0) sprintf(
               " %s fly(s) are not shown: above the dilutions used, or no estimate.", off))) +
      theme_classic(base_size = 13) +
      theme(legend.position = "top",
            axis.text.x = element_text(angle = 30, hjust = 1))
  })

  ## -- downloads --------------------------------------------------------
  ## est_ok(), not est(): a download that meets a validation error shows the
  ## browser an error page rather than the message on the tab. Writing the
  ## reason into the file instead means the button always returns something
  ## that says what happened.
  output$dl_fly <- downloadHandler(
    filename = function() paste0("load_per_fly_", Sys.Date(), ".csv"),
    content  = function(f) {
      e <- est_ok()
      if (is.null(e))
        writeLines(paste("No estimates to write. Press \"Estimate loads\",",
                         "and see the Per-fly loads tab for what is missing."), f)
      else
        write.table(e, f, sep = input$sep, dec = input$dec,
                    row.names = FALSE, quote = TRUE)
    }
  )

  output$dl_log <- downloadHandler(
    filename = function() paste0("load_per_fly_settings_", Sys.Date(), ".txt"),
    content = function(f) {
      ch <- checks(); m <- dil_map()
      l <- c(
        "Per-fly load estimation: settings and checks",
        paste("Date:", Sys.time()),
        paste("R:", R.version.string),
        "",
        "FILES",
        paste(" layout:", input$layout_f$name),
        paste(" counts:", paste(input$counts_f$name, collapse = ", ")),
        paste(" separator:", dQuote(input$sep), " decimal:", dQuote(input$dec)),
        "",
        "PLATES AND WELLS",
        paste(" plate name taken from:", input$plate_src),
        paste(" plates matched:", input$plate_match),
        paste(" layout gives:", input$layout_mode),
        "",
        "DILUTIONS",
        paste(" source:", input$dil_mode),
        if (input$dil_mode != "col" && !is.null(m))
          paste("  ", m$Key, "->", m$Dilution_factor) else
            paste("  column:", input$cnt_dil),
        "",
        "ESTIMATION",
        paste(" loadEstimate() version:", fn_src()),
        paste(" homogenate volume (uL):", input$homog),
        paste(" volume per spot:", if (input$vol_src == "fixed")
          input$vol_fixed else paste("column", input$cnt_vol)),
        paste(" ceiling on a readable count:",
              if (is.na(ceil())) "none" else ceil()),
        paste(" spots above it:",
              c(ignore = "left out, the rest corrected for the ceiling (truncated Poisson)",
                censor = "kept as counts known to exceed it (censored Poisson)",
                none   = "not applicable")[[input$above]]),
        paste(" log base:", input$logbase),
        paste(" dilutions recorded twice:", input$dup_action),
        "",
        "CHECKS",
        paste(" spots with colonies and no fly:", nrow(ch$orphans)),
        paste(" same spot recorded twice:", nrow(ch$dupspot)),
        paste(" dilutions recorded twice:",
              if (is.null(ch$rep)) 0 else nrow(ch$rep)),
        "",
        " spots left out:",
        paste("  ", ch$drop$Reason, ":", ch$drop$Spots)
      )
      writeLines(unlist(l), f)
    }
  )

  ## -- help -------------------------------------------------------------
  output$help <- renderUI(HTML('
<h4>What the app does</h4>
<p>It turns colony counts from spot plates into one bacterial load per fly, with
a standard error and a detection limit for each. It stops there. The analyses
that follow (injected dose, early proliferation, load at death, set point load)
take this table as their input and are kept in their own scripts, because they
have little in common beyond it.</p>

<p>Each count is treated as a Poisson draw whose mean is the load per &micro;L of
homogenate multiplied by the volume of homogenate in the drop, and a fly\'s load
is the value under which its whole series of counts is most likely. Treating the
drops as independent is an approximation, since each fly is diluted once and the
drops of a dilution come from the same well. It leaves the load unbiased and
makes the standard error slightly optimistic, in the same way for every fly and
every group, so read that standard error as the precision of the counts rather
than as the whole measurement error.</p>

<h4>The two files</h4>
<p><b>Layout</b>, one row per fly, or one row per fly and plate. It needs a well,
a fly identifier, and a plate if the flies differ between plates. Every other
column is carried through to the output, so put sex, genotype, age, box, time
post-injection and anything else there.</p>

<p><b>Counts</b>, one row per spot: a plate, a well and a number of colonies.
Volume, replicate drop and dilution are optional columns; the app can take each
of them from a setting instead. Several files can be loaded at once, and the
plate can be the file name rather than a column.</p>

<h4>Where the dilution comes from</h4>
<p>Four arrangements are supported, and the right one depends on how the
dilution series is laid out on the plate.</p>
<ul>
<li><b>A column in the counts file.</b> Each spot carries its own dilution.</li>
<li><b>The row of the well.</b> One fly per column, the dilution series running
down the rows: 12 flies and 8 dilutions per plate.</li>
<li><b>The column of the well.</b> One fly per row, the series running across:
8 flies and 12 dilutions per plate.</li>
<li><b>The plate.</b> One dilution per plate, so a whole 96-well dilution plate
is stamped onto one agar plate and the series is several plates. The layout can
then give the well alone, with the same flies on every plate.</li>
</ul>
<p>In the last three the mapping is edited in the app: the keys found in the
data are listed and a dilution factor is set against each, either by typing or
by filling a series. A factor of 1 (or 0) is undiluted, 5 is 1/5, 25 is 1/25.</p>

<h4>What is checked</h4>
<ul>
<li>Plates that appear in one file and not the other.</li>
<li>Wells holding colonies to which no fly is assigned, which usually means the
plate numbers do not line up.</li>
<li>The same spot recorded twice, which cannot be right and stops the run.</li>
<li>The same dilution recorded twice for one fly. The ratio of the two copies
tells the two cases apart: near 1 and the dilution really was spotted twice;
near the dilution step and one copy carries the wrong label, which would put
every load for that fly out by that factor.</li>
<li>Counts per dilution, as a table: how many spots are countable, how many sit
above the ceiling and how many were too many to read. A series that does not
step down is visible here.</li>
</ul>

<h4>Detection limit</h4>
<p>Each fly gets its own, equal to one colony over the whole volume plated for
it, scaled to the homogenate. It differs between flies when different dilutions
were spotted. It is the load a single colony implies, not the load at which
detection is reliable: with three undiluted 5 &micro;L drops of a 250 &micro;L
homogenate it is about 17 bacteria per fly, while a fly carrying 50 bacteria is
the one that yields at least one colony 95% of the time.</p>

<h4>Spots above the ceiling</h4>
<p>Counts stop being reliable once colonies merge. Spots above the ceiling can
be left out of that fly\'s estimate, or kept as counts known only to exceed it.
These are different estimators and the choice is recorded in the settings file.
Leaving them out discards the spots that carry most of the information at high
load.</p>
'))
}

shinyApp(ui, server)
