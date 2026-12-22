# Per-fly load app: tidy, check, and rebuild its page before pushing.
# Open R in the repository root (the folder holding index.html and LoadEstimateApp/)
# and run:  source("run_me.R")
# Nothing is committed or pushed, and index.html is never touched.

stopifnot("Run this from the repository root, which holds LoadEstimateApp/." =
            dir.exists("LoadEstimateApp"))

## 1. the app folder must hold the app and nothing else ----------------------------------------
# Everything in it is bundled into the page that every visitor downloads.
# The example files live in templates/.
keep  <- "app.R"
extra <- setdiff(list.files("LoadEstimateApp", all.files = TRUE, no.. = TRUE), keep)
if (length(extra)) {
  dir.create("tools", showWarnings = FALSE)
  for (f in extra) {
    from <- file.path("LoadEstimateApp", f)
    if (grepl("\\.R$", f, ignore.case = TRUE)) {
      file.rename(from, file.path("tools", f)); cat("moved to tools/      :", f, "\n")
    } else {
      unlink(from, recursive = TRUE);           cat("removed from the app :", f, "\n")
    }
  }
} else cat("LoadEstimateApp/ already holds only app.R\n")
unlink(list.files(".", pattern = "^\\.DS_Store$", recursive = TRUE, all.files = TRUE))

## 2. packages ----------------------------------------------------------------------------------
need <- c("shiny", "DT", "dplyr", "ggplot2")
miss <- need[!vapply(need, requireNamespace, TRUE, quietly = TRUE)]
if (length(miss))
  stop("Install these first:\n  install.packages(c(",
       paste0('"', miss, '"', collapse = ", "), "))")

## 3. the estimator in app.R is still the published one -------------------------------------------
# app.R inlines loadEstimateOneSample() and loadEstimate() so that it is one
# self-contained file. src/method/loadEstimate.R is the same code as a file, and the
# protocol states that the two are the same. This checks that, then re-runs the
# estimator on one fly of the plate example, whose load is known.
src <- parse("LoadEstimateApp/app.R")                      # stops here on a syntax error
env <- new.env(); i <- 0
for (e in src) {
  if (is.call(e) && identical(as.character(e[[1]]), "<-") &&
      as.character(e[[2]]) %in% c("loadEstimateOneSample", "loadEstimate")) {
    eval(e, env); i <- i + 1
  }
}
stopifnot("app.R no longer defines both estimator functions." = i == 2)

ref <- "src/method/loadEstimate.R"
if (file.exists(ref)) {
  renv <- new.env(); sys.source(ref, renv)
  same <- vapply(c("loadEstimateOneSample", "loadEstimate"), function(f)
    identical(deparse(body(get(f, env))), deparse(body(get(f, renv)))), TRUE)
  cat("estimator in app.R matches", ref, ":", all(same), "\n")
  if (!all(same))
    stop("app.R and ", ref, " have drifted apart. The protocol says they are the same code: ",
         "make them agree before pushing.")
} else cat("note:", ref, "not found, so the two copies were not compared\n")

# Fly A2 of the plate example, under the app's own defaults: ceiling 30, drops
# above it kept as counts known to exceed it, as the protocol prescribes.
chk <- env$loadEstimateOneSample(cfu = c(Inf, Inf, 250, 242, 14, 23, 2, 1),
                                 dilution = 1 / c(1, 1, 100, 100, 1000, 1000, 10000, 10000),
                                 volume = 5, maxCFU = 30, ignoreAboveMaxCFU = FALSE, logbase = 10)
cat("estimator check (fly A2 of the plate example):",
    sprintf("%.3f log10, se %.3f", chk$logload, chk$se.logload), "\n")
stopifnot("The estimator no longer returns the expected load for fly A2." =
            abs(chk$logload - 3.561) < 0.01)

## 4. optional: look at the app locally ------------------------------------------------------------
# shiny::runApp("LoadEstimateApp")        # uncomment, run, then press Esc to stop

## 5. rebuild this app's page ----------------------------------------------------------------------
# GitHub Pages serves this repository from the root of main, so index.html stays the
# CFU Drop Counter at .../cfu-drop-counter/ and the Shiny app is published beside it
# in load-app/, at .../cfu-drop-counter/load-app/. Nothing here writes to index.html.
OUT <- "load-app"
version <- sub('.*"(.*)".*', "\\1",
               grep("^APP_VERSION", readLines("LoadEstimateApp/app.R"), value = TRUE)[1])
if (!requireNamespace("shinylive", quietly = TRUE))
  stop('Install shinylive first: install.packages("shinylive")')
shinylive::export("LoadEstimateApp", OUT)
if (!file.exists(".nojekyll")) file.create(".nojekyll")   # at the root, where Pages reads it
# app.json holds app.R as a JSON string, with its quotes escaped, so the file is
# decoded before being searched rather than read as text.
bundle <- jsonlite::fromJSON(file.path(OUT, "app.json"), simplifyVector = FALSE)
inside <- paste(vapply(bundle, function(f) if (is.character(f$content)) f$content else "", ""),
                collapse = "\n")
ok <- grepl(paste0('APP_VERSION <- "', version, '"'), inside, fixed = TRUE)
cat(OUT, "/app.json holds: ", if (ok) "the new code" else
    "THE OLD CODE - the export did not take", "\n", sep = "")
if (!ok) stop("Do not push: the page was not rebuilt from the current app.R")
stopifnot("index.html was modified, which should never happen here." =
            file.exists("index.html"))
# httpuv::runStaticServer(".")   # optional: view the whole site as GitHub serves it, Esc to stop

cat("\n--------------------------------------------------\n")
cat("app.R version :", version, "\n")
cat("published at  : <your Pages address>/", OUT, "/\n", sep = "")
cat("--------------------------------------------------\n")
cat("\nAll good. Commit and push in GitHub Desktop, with a message such as\n",
    '  "Per-fly load app v', version, '"\n',
    "then reload the page with Cmd+Shift+R.\n", sep = "")
