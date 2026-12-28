# frozen_string_literal: true

# main Ractor がブロックしている間、Ractor#value を呼ばれずに終わった Ractor の objspace が吸収されずにたまり続け、
# Ractor の生成がだんだん遅くなることを示す再現スクリプト
#
#   - maker: Ractor を 1 つ作っては終了を待ち（join はしない）、参照を捨てる。COUNT 個まで繰り返す
#   - main: maker が終わるまで待つ。MAIN=blocked なら眠ったまま、MAIN=awake なら 10 ms ごとに起きる
#
# 使い方:
#   MAIN=blocked ruby repro_orphan_objspace_main_blocked.rb
#   MAIN=awake   ruby repro_orphan_objspace_main_blocked.rb
Warning[:experimental] = false

COUNT = Integer(ENV.fetch('COUNT', '50000'))
STEP  = COUNT / 5
MAIN  = ENV.fetch('MAIN', 'blocked')

def rss_mb = File.read('/proc/self/status')[/VmRSS:\s+(\d+)/, 1].to_i / 1024

$stdout.sync = true
puts "#{RUBY_DESCRIPTION}\nMAIN=#{MAIN} COUNT=#{COUNT}"

maker = Ractor.new do
  done = Ractor::Port.new
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  1.upto(COUNT) do |i|
    Ractor.new(done) { |port| port << true }
    done.receive
    next unless (i % STEP).zero?

    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    puts format('%7d 個: 直近 %d 個に %.2f 秒  RSS %d MB', i, STEP, now - t, rss_mb)
    t = now
  end
end

if MAIN == 'awake'
  waiter = Thread.new { maker.join }
  sleep 0.01 while waiter.alive?
else
  maker.join
end
