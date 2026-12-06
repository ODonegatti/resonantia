<#
.SYNOPSIS
  Executa de forma 100% reproduzível os 3 cenários oficiais k6 do RESONANTIA via Docker (grafana/k6)
  contra o stack real (Nginx -> Spring Boot 3 API -> Redis 7 + PostgreSQL 16 -> Workers PyTorch CPU)
  e consolida os resultados reais em web/assets/benchmarks/benchmarks.v1.json e loadtests/results/BENCHMARK_REPORT.md.
#>
param(
    [int]$BatchSize = 12,
    [int]$TrackDurationSec = 120,
    [int]$DedupVus = 200,
    [int]$PeakReadVus = 300,
    [string]$K6Image = "grafana/k6:latest"
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$resultsDir = Join-Path $repoRoot "loadtests\results"
$fixturesDir = Join-Path $repoRoot "loadtests\fixtures"
New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null

function Invoke-Checked {
    param([string]$Label, [scriptblock]$Action)
    Write-Host ""
    Write-Host "=== $Label ===" -ForegroundColor Cyan
    & $Action
    if ($LASTEXITCODE -ne 0) {
        throw "Falha em '$Label' (exit code $LASTEXITCODE)."
    }
}

function Wait-ForHealth {
    param([int]$TimeoutSec = 90)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $resp = Invoke-WebRequest -Uri "http://localhost:3000/api/health" -UseBasicParsing -TimeoutSec 3
            if ($resp.StatusCode -eq 200 -and $resp.Content -match '"status"\s*:\s*"UP"') {
                return
            }
        } catch {
            Start-Sleep -Seconds 2
            continue
        }
        Start-Sleep -Seconds 2
    }
    throw "Timeout aguardando http://localhost:3000/api/health ficar UP."
}

function Wait-ForWorkersReady {
    param([int]$ExpectedWorkers, [int]$TimeoutSec = 90)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $healthyCount = @(docker compose ps --filter "status=running" --format "{{.Name}}|{{.Health}}" | Where-Object { $_ -match "worker.*\|healthy" }).Count
        if ($healthyCount -ge $ExpectedWorkers) {
            return
        }
        Start-Sleep -Seconds 2
    }
    throw "Timeout aguardando $ExpectedWorkers workers ficarem healthy."
}

function Reset-DataStores {
    Invoke-Checked "Limpando PostgreSQL (tracks/jobs/beatmaps/runs) e Redis" {
        docker compose exec -T postgres psql -U resonantia -d resonantia -c "TRUNCATE TABLE runs, beatmaps, analysis_jobs, tracks CASCADE;" | Out-Null
        if ($LASTEXITCODE -ne 0) { return }
        docker compose exec -T redis redis-cli FLUSHALL | Out-Null
    }
}

# 1. Gera fixtures determinísticas de áudio (12 x 120s MP3 + dedup/leaderboard samples)
Invoke-Checked "Gerando fixtures determinísticas k6" {
    docker run --rm -v "${repoRoot}:/repo" resonantia-worker:test python /repo/loadtests/fixtures/generate_fixtures.py --out-dir /repo/loadtests/fixtures --scale-count $BatchSize --scale-duration-sec $TrackDurationSec
}

$scaleMeta = @{}

try {
    # 2. Cenário #1: 1 vs 2 vs 4 Workers PyTorch (RATE_LIMIT_ENABLED=false para throughput puro)
    $env:RATE_LIMIT_ENABLED = "false"
    Invoke-Checked "Subindo infraestrutura base (postgres, redis, api, web com RATE_LIMIT_ENABLED=false)" {
        docker compose up -d --build --force-recreate api web postgres redis
    }
    Wait-ForHealth

    foreach ($workers in @(1, 2, 4)) {
        Invoke-Checked "Preparando ambiente limpo para --scale worker=$workers" {
            docker compose stop worker | Out-Null
            docker compose rm -f worker | Out-Null
        }
        Reset-DataStores
        Invoke-Checked "Subindo pool horizontal com --scale worker=$workers" {
            docker compose up -d --build --scale "worker=$workers" --no-recreate api web postgres redis worker
        }
        Wait-ForHealth
        Wait-ForWorkersReady -ExpectedWorkers $workers

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Invoke-Checked "Executando k6 scale-workers.js ($workers worker(s))" {
            docker run --rm --network resonantia-net -v "${repoRoot}\loadtests:/loadtests" `
                -e BASE_URL=http://web:80/api `
                -e "WORKER_REPLICAS=$workers" `
                -e "BATCH_SIZE=$BatchSize" `
                -e "SUMMARY_OUT=/loadtests/results/scale-workers-${workers}w.json" `
                $K6Image run /loadtests/scripts/scale-workers.js
        }
        $sw.Stop()

        # Coleta distribuição real por worker_id no PG + XPENDING/DLQ no Redis
        $distRaw = docker compose exec -T postgres psql -U resonantia -d resonantia -t -A -F "|" -c "SELECT COALESCE(worker_id,'unknown'), COUNT(*) FROM analysis_jobs WHERE status='COMPLETED' GROUP BY worker_id ORDER BY 1;"
        $distMap = @{}
        foreach ($line in $distRaw) {
            if ($line -match "^([^|]+)\|(\d+)$") {
                $distMap[$matches[1]] = [int]$matches[2]
            }
        }
        $xpendingCount = [int]((docker compose exec -T redis redis-cli XPENDING resonantia:tracks:stream audio-workers | Select-Object -First 1) -replace "\D", "")
        if (-not $xpendingCount) { $xpendingCount = 0 }
        $dlqLen = [int]((docker compose exec -T redis redis-cli XLEN resonantia:tracks:dlq) -replace "\D", "")
        if (-not $dlqLen) { $dlqLen = 0 }

        $scaleMeta["$workers"] = @{
            wall_clock_ms = [int]$sw.ElapsedMilliseconds
            worker_distribution = $distMap
            xpending_after = $xpendingCount
            dlq_after = $dlqLen
        }
    }

    # 3. Cenário #2: Deduplicação SHA-256 sob 200 VUs concorrentes (RATE_LIMIT_ENABLED=false)
    docker compose stop worker | Out-Null
    Reset-DataStores
    docker compose up -d --scale worker=4 worker | Out-Null
    Wait-ForWorkersReady -ExpectedWorkers 4

    Invoke-Checked "Executando k6 dedup-cache.js ($DedupVus VUs)" {
        docker run --rm --network resonantia-net -v "${repoRoot}\loadtests:/loadtests" `
            -e BASE_URL=http://web:80/api `
            -e "DEDUP_VUS=$DedupVus" `
            -e "DEDUP_ITERS_PER_VU=2" `
            -e "CHART_VUS=100" `
            -e "SUMMARY_OUT=/loadtests/results/dedup-cache.json" `
            $K6Image run /loadtests/scripts/dedup-cache.js
    }

    $totalJobsDedup = [int]((docker compose exec -T postgres psql -U resonantia -d resonantia -t -A -c "SELECT COUNT(*) FROM analysis_jobs;") -replace "\D", "")
    $scaleMeta["dedup_meta"] = @{
        total_jobs_in_db = $totalJobsDedup
        duplicate_jobs_created = [Math]::Max(0, $totalJobsDedup - 1)
    }

    # 4. Cenário #3: Leaderboard Stress (150-300 VUs) + Validação real de 429 (RATE_LIMIT_ENABLED=true)
    $env:RATE_LIMIT_ENABLED = "true"
    $env:RATE_LIMIT_RUNS_PER_MIN = "30"
    docker compose stop worker | Out-Null
    Reset-DataStores
    Invoke-Checked "Reiniciando API com RATE_LIMIT_ENABLED=true (30 runs/min) e 4 workers" {
        docker compose up -d --force-recreate api
        if ($LASTEXITCODE -ne 0) { return }
        docker compose up -d --scale worker=4 worker
    }
    Wait-ForHealth
    Wait-ForWorkersReady -ExpectedWorkers 4

    $manifest = Get-Content (Join-Path $fixturesDir "fixtures_manifest.json") -Raw | ConvertFrom-Json
    $lbSha = $manifest.leaderboard_seed.sha256

    # Ingere 1 faixa real pelo fluxo HTTP e semeia 50 runs históricas no PG para aquecer o Redis ZSET
    Invoke-Checked "Ingerindo faixa de seed do leaderboard via Nginx + worker PyTorch" {
        docker run --rm --network resonantia-net -v "${repoRoot}\loadtests:/loadtests:ro" resonantia-worker:test python /loadtests/scripts/seed_leaderboard_track.py http://web:80/api /loadtests/fixtures/leaderboard_seed.mp3
    }

    Invoke-Checked "Semeando 50 runs históricas no PostgreSQL para warmup do Redis ZSET" {
        $sql = @"
INSERT INTO runs (track_sha256, player_tag, score, accuracy, max_combo, perfect_count, great_count, off_beat_count, telemetry_json)
SELECT '$lbSha', 'SeedPlayer_' || lpad(g::text, 3, '0'), 10000 + (g * 250), 91.50, 20 + (g % 30), 35, 5, 1, '{"rank":"S","seed":true}'::jsonb
FROM generate_series(1, 50) AS g;
"@
        $sql | docker compose exec -T postgres psql -U resonantia -d resonantia | Out-Null
    }

    Invoke-Checked "Executando k6 leaderboard-stress.js (pico $PeakReadVus VUs + 429)" {
        docker run --rm --network resonantia-net -v "${repoRoot}\loadtests:/loadtests" `
            -e BASE_URL=http://web:80/api `
            -e "TRACK_SHA256=$lbSha" `
            -e "PEAK_READ_VUS=$PeakReadVus" `
            -e "WRITE_ATTEMPTS=75" `
            -e "SUMMARY_OUT=/loadtests/results/leaderboard-stress.json" `
            $K6Image run /loadtests/scripts/leaderboard-stress.js
    }

    # 5. Grava metadados do ambiente e consolida benchmarks.v1.json + BENCHMARK_REPORT.md
    $cpuCount = [Environment]::ProcessorCount
    $runnerMeta = @{
        environment = @{
            host_os = [System.Environment]::OSVersion.VersionString
            host_logical_cpus = $cpuCount
            torch_num_threads = 2
            scale_track_duration_sec = $TrackDurationSec
            target_proxy = "http://web:80/api"
            k6_image = $K6Image
        }
        scale_meta = $scaleMeta
    }
    $runnerMetaJson = $runnerMeta | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText((Join-Path $resultsDir "runner-metadata.json"), $runnerMetaJson, [System.Text.UTF8Encoding]::new($false))

    Invoke-Checked "Consolidando web/assets/benchmarks/benchmarks.v1.json e BENCHMARK_REPORT.md" {
        docker run --rm -v "${repoRoot}:/repo" resonantia-worker:test python /repo/loadtests/scripts/aggregate_benchmarks.py `
            --ml-eval /repo/ml/reports/tcn_v1_eval.json `
            --results-dir /repo/loadtests/results `
            --out-json /repo/web/assets/benchmarks/benchmarks.v1.json `
            --out-md /repo/loadtests/results/BENCHMARK_REPORT.md
    }
} finally {
    # Garante restauração segura do rate limit padrão
    $env:RATE_LIMIT_ENABLED = "true"
    $env:RATE_LIMIT_RUNS_PER_MIN = "30"
    docker compose up -d --scale worker=4 | Out-Null
}

Write-Host ""
Write-Host "TODOS OS 3 CENARIOS K6 CONCLUIDOS COM SUCESSO!" -ForegroundColor Green
