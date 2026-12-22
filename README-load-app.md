# Per-fly bacterial load from spot-plating counts

A Shiny app that turns colony counts from spot plates into one bacterial load
per fly, with a standard error and a detection limit for each.

It stops at the per-fly table. The four measurements in the protocol (injected
dose, early proliferation, load at death, set point load) all produce that same
table and then diverge completely, so the analyses that follow stay in their own
scripts and take this table as input.

Each count is treated as a Poisson draw whose mean is the load per µL of
homogenate multiplied by the volume of homogenate in the drop, and a fly's load
is the value under which its whole series of counts is most likely. Treating the
drops as independent is an approximation, since each fly is diluted once and the
drops of a dilution come from the same well. It leaves the load unbiased and
makes the standard error slightly optimistic, in the same way for every fly and
every group, so read that standard error as the precision of the counts rather
than as the whole measurement error.

## Running it

```r
# once
install.packages(c("shiny", "DT", "dplyr", "ggplot2"))

# every time
shiny::runApp("LoadEstimateApp")
```

`run_me.R` does the same from the repository root and checks the folder before a
push: open R there and `source("run_me.R")`. It is for working on the app, not
for using it.

`app.R` is self-contained: `loadEstimate()` and `loadEstimateOneSample()` are
inlined in it, copied verbatim from the authors' utility file so that the app
and the published analyses use the same estimator. There is nothing to place
beside it, and the file can be distributed on its own.

If your own version of the function moves on from the one here, it can be loaded
from the Files tab without editing `app.R`. It is read into an environment of its
own, so the two versions cannot be confused, and the one in use is named on that
tab and written into the settings export. That path runs the file as R code, so
load only your own.

## The two input files

`templates/` holds two worked examples, one for each shape the layout can take.

**`layout_example.csv` + `counts_example.csv`** — the layout gives the well
only. 24 flies of two genotypes, two sexes and two ages, spotted in duplicate at
five dilutions over five agar plates, 240 spots. The same flies sit in the same
wells on every plate, so the layout is one row per fly and names no plate. The
dilution appears both as its own column and as one per plate, so this set works
on the app's defaults and can also be used to try the per-plate dilution. One
fly's load is above the dilutions used, which is what that status looks like.

**`plate_layout_example.csv` + `plate_counts_example.csv`** — the layout gives
plate and well. 48 flies in two batches of 24, each batch spotted at four
dilutions on its own four agar plates, so different flies sit on different
plates and the layout must name one: 192 layout rows, 384 spots over 8 plates.
The two files spell the plates differently, `plate01` against `plate1`, as real
files often do. Matching exactly joins none of the eight plates and matching on
the number in the name joins all eight, so the app chooses the number and says
why.

Both example sets were built from known loads, and both were checked by solving
the estimator's likelihood independently of the app: the well-only set returns a
median of −0.014 log₁₀ from the truth over 23 of its 24 flies, and the plate set
+0.007 log₁₀ over all 48, with a mean absolute error near 0.06 log₁₀ in each.
That is the size of the measurement error the protocol quotes, so a run on
either set that comes back near those figures is working.

**Layout**, one row per fly, or one row per fly and plate:

| WELL | ID   | Sex    | Line    | Age_at_infection | Box   |
|------|------|--------|---------|------------------|-------|
| A1   | F001 | Female | CantonS | 10               | boxA1 |

Only the well and the fly identifier are required, plus a plate when the flies
differ between plates. Every other column is carried through to the output, so
sex, genotype, age, box, time post-injection and anything else belong here.

**Counts**, one row per spot:

| Plate  | WELL | Replicate | Volume | Dilution | CFU |
|--------|------|-----------|--------|----------|-----|
| agar01 | A1   | 1         | 5      | 1        | Inf |
| agar04 | A1   | 1         | 5      | 1000     | 21  |

Plate, well and colonies are required. Volume, replicate drop and dilution are
optional columns; the app can take each from a setting instead. Several counts
files can be loaded at once, and the plate can be the file name rather than a
column. `Inf`, `TNTC`, `lawn`, `confluent` and anything starting with `>` are
read as too many colonies to count.

## Where the dilution comes from

Four arrangements, chosen on the Dilutions tab:

| Setting | Layout on the plate |
|---|---|
| A column in the counts file | each spot carries its own dilution |
| The row of the well | one fly per column, series down the rows: 12 flies × 8 dilutions |
| The column of the well | one fly per row, series across: 8 flies × 12 dilutions |
| The plate | one dilution per plate, so a whole 96-well dilution plate is stamped onto one agar plate and the series is several plates |

In the last three the mapping is edited in the app: the keys found in the data
are listed and a dilution factor is set against each, by typing or by filling a
series. A factor of 1 (or 0) is undiluted, 5 is 1/5, 25 is 1/25.

With one dilution per plate the layout can give the well alone, since the same
flies sit in the same wells on every plate of the series.

## What is checked before anything is estimated

- Plates appearing in one file and not the other.
- A well holding more than one fly in the layout.
- Wells holding colonies to which no fly is assigned, which usually means the
  plate names do not line up.
- The same spot recorded twice, which cannot be right and stops the run.
- The same dilution recorded twice for one fly. The ratio of the two copies
  separates the two cases: near 1 and the dilution really was spotted twice;
  near the dilution step and one copy carries the wrong label, which would put
  every load for that fly out by that factor.
- Counts per dilution: how many spots are countable, how many sit above the
  ceiling, how many were too many to read. A series that does not step down is
  visible here.

A layout column whose name is also a counts column is renamed with the suffix
`_layout`, and the app says which. This matters for `Replicate`, which means the
experimental replicate in one file and which drop of a dilution in the other.

## Output

One row per fly: the layout metadata, the number of spots and how they were
classified, the detection limit, the load per fly and its standard error on the
log scale, and a status (detected, not detected, above the dilutions used, no
estimate). A second download records every setting and the result of each check,
for the methods section.

## Two settings that are not conventions

**The ceiling.** Counts stop being reliable once colonies merge, and the three
options are different estimators rather than a strict one and a loose one.

| Setting | What `loadEstimate()` does |
|---|---|
| Leave them out, correct the rest | drops the spots above the ceiling and conditions the counts that remain on being at or below it: a right-truncated Poisson (`ignoreAboveMaxCFU = TRUE`) |
| Keep them as counts known to exceed it | treats each as an observation above the ceiling and the rest as plain Poisson: a censored likelihood (`ignoreAboveMaxCFU = FALSE`), which uses every spot |
| No ceiling | every finite count as it stands (`maxCFU = NA`) |

Leaving spots out is not the same as discarding information without correction,
which is what it would be if the kept counts were treated as plain Poisson; the
truncation term is what makes it a defensible estimator. It still uses fewer
spots than the censored version at high load. The setting is recorded in the
export.

**The log base.** It rescales the numbers and changes no fit. The protocol uses
log10 for load at death and log2 for proliferation and set point.

## Detection limit

Each fly gets its own, equal to one colony over the whole volume plated for it,
scaled to the homogenate. It differs between flies when different dilutions were
spotted. It is the load a single colony implies, not the load at which detection
is reliable: with three undiluted 5 µL drops of a 250 µL homogenate it is about
17 bacteria per fly, while a fly carrying 50 bacteria is the one that yields at
least one colony 95% of the time.
