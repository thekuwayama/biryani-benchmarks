#!/usr/bin/env ruby
# YJIT の有無、biryani のバージョン、プールの有無を変えて h2load で計測する。
# 計測ごとにサーバーを起動し直し、1 周ごとに全条件を 1 回ずつ計測する（時間による変動を条件間で偏らせないため）。
#
# 実行方法（YJIT を有効にしてビルドした Ruby が必要）:
#   LIBS=0.0.18=/path/to/v0.0.18/lib,0.0.19=/path/to/v0.0.19/lib ruby load/bench_yjit.rb
# 環境変数:
#   LIBS    ラベル=biryani の lib ディレクトリ。カンマ区切り（デフォルト: raw/biryani/lib）
#   POOLS   stream_workers:max_connections。"-" は指定なし。カンマ区切り（デフォルト: -:-）。0.0.18 以前は -:- だけ使える
#   JITS    off,on（デフォルト: off,on）
#   C, M, N h2load のパラメータ（デフォルト: 25, 50, 10000）
#   REPEAT  周回数（デフォルト: 3）
#   WARMUP  計測前に同じサーバーへ送るリクエスト数（デフォルト: 0）。0 なら YJIT のコンパイル時間も計測に含まれる
#   MAIN_WAKE サーバーの main Ractor を起こす間隔（秒）。未設定なら main Ractor は眠ったまま

require 'socket'

PORT   = 8895
C      = Integer(ENV['C'] || 25)
M      = Integer(ENV['M'] || 50)
N      = Integer(ENV['N'] || 10_000)
T      = [10, C].min
REPEAT = Integer(ENV['REPEAT'] || 3)
WARMUP = Integer(ENV['WARMUP'] || 0)
LIBS   = (ENV['LIBS'] || "current=#{File.expand_path('../raw/biryani/lib', __dir__)}").split(',').map { |s| s.split('=', 2) }.freeze
POOLS  = (ENV['POOLS'] || '-:-').split(',').freeze
JITS   = (ENV['JITS'] || 'off,on').split(',').freeze
TICKS  = Integer(`getconf CLK_TCK`)

abort 'this Ruby was built without YJIT' if JITS.include?('on') && !defined?(RubyVM::YJIT)

SERVER_SCRIPT = <<~RUBY
  require 'socket'
  require 'biryani'
  trap(:TERM) do
    if defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?
      s = RubyVM::YJIT.runtime_stats
      warn "YJIT " + s.slice(:compiled_iseq_count, :invalidation_count, :code_region_size, :yjit_alloc_size, :compile_time_ns).inspect
    end
    exit!(0)
  end
  workers, conns = ARGV.map { |s| s == '-' ? nil : Integer(s) }
  opts = { stream_workers: workers, max_connections: conns }.compact.freeze
  Ractor.new(opts) do |o|
    s = TCPServer.open(#{PORT})
    app = Ractor.shareable_proc do |_, res|
      res.status = 200
      res.content = 'OK'
    end
    Biryani::Server.new(app, **o).run(s)
  end
  ENV['MAIN_WAKE'] ? loop { sleep Float(ENV['MAIN_WAKE']) } : sleep
RUBY

# サーバーが起動前に落ちたら、待ち続けずに止める
def wait_for_server(pid)
  loop do
    TCPSocket.new('localhost', PORT).close
    break
  rescue Errno::ECONNREFUSED
    abort "server process #{pid} exited before listening" if Process.waitpid(pid, Process::WNOHANG)
    sleep 0.1
  end
  sleep 0.5
end

def cpu_seconds(pid)
  fields = File.read("/proc/#{pid}/stat").split(') ').last.split
  (fields[11].to_i + fields[12].to_i).fdiv(TICKS)
end

def to_ms(str)
  value = str.to_f
  case str
  when /us\z/ then value / 1000
  when /ms\z/ then value
  else value * 1000
  end
end

def h2load(requests)
  `h2load -n#{requests} -c#{C} -m#{M} -t#{T} http://localhost:#{PORT} 2>&1`
end

def measure(lib, pool, jit)
  pid = spawn(RbConfig.ruby, jit == 'on' ? '--yjit' : '--disable-yjit', '-W:no-experimental', '-I', lib, '-e', SERVER_SCRIPT, *pool.split(':'))
  wait_for_server(pid)
  h2load(WARMUP) if WARMUP.positive?
  cpu = cpu_seconds(pid)
  out = h2load(N)
  latency = out[/time for request:\s+(.+)/, 1].to_s.split
  {
    rps: out[%r{finished in [\d.]+\w+, ([\d.]+) req/s}, 1].to_f,
    mean: to_ms(latency[2].to_s),
    ok: out[/(\d+) succeeded/, 1].to_i,
    ok2xx: out[/status codes: (\d+) 2xx/, 1].to_i,
    cpu: (cpu_seconds(pid) - cpu) * 1_000_000 / N,
    rss: File.read("/proc/#{pid}/status")[/VmHWM:\s+(\d+)/, 1].to_i / 1024
  }
ensure
  if pid
    Process.kill('TERM', pid)
    Process.wait(pid)
    sleep 0.5
  end
end

def median(values)
  sorted = values.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

$stdout.sync = true
puts RUBY_DESCRIPTION, "-n#{N} -c#{C} -m#{M} -t#{T}, REPEAT=#{REPEAT}, WARMUP=#{WARMUP}, MAIN_WAKE=#{ENV['MAIN_WAKE'] || '-'}"

conditions = LIBS.product(POOLS, JITS)
results = Hash.new { |h, k| h[k] = [] }
REPEAT.times do |i|
  # 偶数周は逆順に回し、順番の影響を打ち消す
  (i.even? ? conditions : conditions.reverse).each do |(label, lib), pool, jit|
    r = measure(lib, pool, jit)
    results[[label, pool, jit]] << r
    puts format('run%d %-8s pool=%-6s yjit=%-3s %8.0f req/s  mean %7.2f ms  CPU %5.0f us/req  RSS %4d MB  ok %d/%d (2xx %d)',
                i + 1, label, pool, jit, r[:rps], r[:mean], r[:cpu], r[:rss], r[:ok], N, r[:ok2xx])
  end
end

puts '', '| biryani | pool | YJIT | req/s（中央値） | 最小〜最大 | 平均レイテンシ ms | CPU us/req | 最大 RSS MB | 失敗 |', '|---|---|---|---|---|---|---|---|---|'
results.each do |(label, pool, jit), rs|
  rps = rs.map { |r| r[:rps] }
  puts format('| %s | %s | %s | %.0f | %.0f〜%.0f | %.2f | %.0f | %.0f | %d |',
              label, pool, jit, median(rps), rps.min, rps.max,
              median(rs.map { |r| r[:mean] }), median(rs.map { |r| r[:cpu] }), median(rs.map { |r| r[:rss] }),
              rs.sum { |r| N - r[:ok2xx] })
end
