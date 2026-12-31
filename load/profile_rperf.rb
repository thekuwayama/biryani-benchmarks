#!/usr/bin/env ruby
# rperf で -c25 -m50 をプロファイリング（wall モード: GVL/GC ラベル付き）

require 'socket'
require 'biryani'
require 'rperf'

PORT = 8893
N    = Integer(ENV['N'] || 10_000)
C    = 25
M    = 50
T    = 10
OUT  = ENV['RPERF_OUT'] || '/biryani-benchmarks/raw/rperf_c25_m50_wall.json.gz'

# Ruby 4.1 では IO を Ractor にコピーで渡せないため、TCPServer は Ractor 内で開く。
# BIRYANI_STREAM_POOL=<ワーカー数> で、Stream Ractor の代わりにワーカープールを使う（stream_workers）
Ractor.new(ENV['BIRYANI_STREAM_POOL']&.to_i) do |workers|
  s = TCPServer.open(PORT)
  server = Biryani::Server.new(
    Ractor.shareable_proc do |_, res|
      res.status = 200
      res.content = 'OK'
    end,
    stream_workers: workers
  )
  server.run(s)
end

# サーバー Ractor が listen を始めるまで待つ
begin
  TCPSocket.new('localhost', PORT).close
rescue Errno::ECONNREFUSED
  sleep 0.1
  retry
end

# main Ractor は既定では h2load の終了までブロックしたままになる。
# MAIN_WAKE=<秒> を指定すると、その間隔で main Ractor を起こしながら待つ
def run_h2load(cmd)
  wake = ENV['MAIN_WAKE']
  return system(cmd) if wake.nil?

  pid = spawn(cmd)
  sleep Float(wake) until Process.waitpid(pid, Process::WNOHANG)
end

Rperf.start(output: OUT, mode: :wall) do
  run_h2load("h2load -n#{N} -c#{C} -m#{M} -t#{T} http://localhost:#{PORT}")
end

puts "rperf wall profile saved to #{OUT}"
puts "report: rperf report --top #{OUT}"
