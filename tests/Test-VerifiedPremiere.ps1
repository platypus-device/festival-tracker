$ErrorActionPreference = "Stop"
Import-Module (Join-Path $PSScriptRoot "../src/FestivalTracker.psm1") -Force

function Assert-Premiere([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message"
}

$berlin = [pscustomobject]@{ id="berlin"; title="Josephine"; festival="Berlinale"; year=2026; tmdb_id=1299329; imdb_id="tt32321285"; film_year=2025; premiere_year=2025; release_year=2026 }
$sundance = [pscustomobject]@{ id="sundance"; title="Josephine"; festival="Sundance"; year=2026; tmdb_id=1299329; imdb_id="tt32321285"; film_year=2025; premiere_year=2026; release_year=2026 }
$wolfram = [pscustomobject]@{ id="wolfram"; title="Wolfram"; festival="Berlinale"; year=2026; film_year=2025; premiere_year=2025; release_year=2026 }

foreach ($selections in @(@($berlin, $sundance, $wolfram), @($sundance, $berlin, $wolfram))) {
    $merged = @(Merge-CanonicalFilmRecords -Selections $selections)
    $j = $merged | Where-Object title -eq "Josephine"
    $w = $merged | Where-Object title -eq "Wolfram"
    Assert-Premiere ($merged.Count -eq 2 -and $j.canonical_key -eq "tmdb:1299329" -and $j.imdb_id -eq "tt32321285" -and $j.premiere_year -eq 2026 -and $j.film_year -eq 2025 -and $j.release_year -eq 2026 -and $j.year_source -eq "sundance_world_premiere") "Both import orders keep the canonical identity and separate years"
    Assert-Premiere ($w.premiere_year -eq 2025 -and $w.release_year -eq 2026 -and $selections.Count -eq 3 -and $berlin.premiere_year -eq 2025) "Wolfram and original selection inputs remain untouched"
}

$last = [pscustomobject]@{ status="not_found"; checkedAt="2026-12-31T02:34:00Z"; torrents=@() }
$before = [datetimeoffset]"2026-12-31T15:59:59Z"
$rollover = [datetimeoffset]"2026-12-31T16:00:00Z"
$nextWeek = [datetimeoffset]"2027-01-06T16:00:00Z"
Assert-Premiere (-not (Test-YtsCatalogResultDue -Film $j -Result $last -Now $before)) "No same-day recheck after a successful not-found"
Assert-Premiere (Test-YtsCatalogResultDue -Film $j -Result $last -Now $rollover) "Corrected Josephine remains due on January 1 Beijing time"
Assert-Premiere ((-not (Test-YtsCatalogResultDue -Film $berlin -Result $last -Now $rollover)) -and (Test-YtsCatalogResultDue -Film $berlin -Result $last -Now $nextWeek)) "The old year would defer checking until January 7 Beijing time"

$module = Get-Module FestivalTracker
& $module {
    $film = [pscustomobject]@{ id="stable"; notion_page_id="original"; title="Josephine"; canonical_key="tmdb:1299329"; tmdb_id=1299329; imdb_id="tt32321285"; film_year=2025; premiere_year=2025; release_year=2026; yts_checked_at="2026-12-19T02:34:00Z"; yts_status="not_found" }
    $script:PremiereTestCalls = @()
    function script:Invoke-NotionRequest {
        param($Method,$Path,$Body)
        $script:PremiereTestCalls += [pscustomobject]@{ method=$Method; path=$Path; body=$Body }
        return [pscustomobject]@{id="original"}
    }
    foreach ($attempt in 1..2) {
        $film.premiere_year = 2025 # stale metadata snapshot handed to the sync
        $synced = Sync-NotionCanonicalFilm -Film $film -DatabaseId "unused" -CatalogOnly
        $call = $script:PremiereTestCalls[-1]
        $props = $call.body.properties
        if ($call.method -ne "PATCH" -or $call.path -ne "/v1/pages/original" -or $props["Premiere Year"].number -ne 2026 -or $props.ContainsKey("Film Year") -or $props.ContainsKey("Release Year") -or $props.ContainsKey("YTS Checked At") -or $synced.yts_checked_at -ne "2026-12-19T02:34:00Z") { throw "FAIL: metadata resync keeps the original page and does not overwrite other years or catalog history" }
    }
    Write-Host "PASS: Metadata resync keeps the original page and catalog history"
}
Import-Module (Join-Path $PSScriptRoot "../src/FestivalTracker.psm1") -Force

$fixture = New-TemporaryFile
try {
    '{"films":[{"title":"Josephine","imdbId":"tt32321285","premiereYear":2025,"filmYear":2025,"releaseYear":2026,"yearSource":"official_festival","selections":[{"festival":"Sundance","festivalYear":2026},{"festival":"Berlinale","festivalYear":2026}],"ytsCatalog":{"status":"not_found","checkedAt":"2026-12-19T02:34:00Z"}},{"title":"Wolfram","premiereYear":2025,"filmYear":2025,"releaseYear":2026,"yearSource":"official_festival","selections":[{"festival":"Berlinale","festivalYear":2026}]}]}' | Set-Content -LiteralPath $fixture.FullName
    $repair = Join-Path $PSScriptRoot "../scripts/Repair-YearMetadata.ps1"
    $first = & $repair -DataPath $fixture.FullName -Apply | ConvertFrom-Json
    $repeat = & $repair -DataPath $fixture.FullName -Apply | ConvertFrom-Json
    $after = (Get-Content -LiteralPath $fixture.FullName -Raw | ConvertFrom-Json).films[0]
    Assert-Premiere ($first.count -eq 1 -and $repeat.count -eq 0 -and $after.premiereYear -eq 2026 -and $after.filmYear -eq 2025 -and $after.releaseYear -eq 2026 -and $after.selections.Count -eq 2 -and $after.ytsCatalog.status -eq "not_found") "Scheduled year repair changes only Josephine, preserves surrounding data, and is idempotent"
} finally {
    Remove-Item -LiteralPath $fixture.FullName
}

