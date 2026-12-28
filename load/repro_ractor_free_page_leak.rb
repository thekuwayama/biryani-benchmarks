# frozen_string_literal: true

# Ruby 4.0 で、Ractor が終了するたびに minor GC が近づくことを示す再現スクリプト
#
# Ractor は確保用に空きのあるページを 1 枚ずつ（slot の大きさごと）借りる。終了時にページは返されるが、
# 空きページのリストには戻らないので、次の GC まで誰も使えない。Ractor を作っては捨てると、
# オブジェクトをほとんど確保しなくても空きページが尽き、GC が走る。
#
# 使い方: ruby repro_ractor_free_page_leak.rb [Ractor の数]
Warning[:experimental] = false

n = Integer(ARGV[0] || 10_000)
reasons = Hash.new(0)

GC.start
before = GC.stat
last = before[:count]
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
n.times do
  Ractor.new { 1 }.value
  count = GC.stat(:count)
  next if count == last

  reasons[GC.latest_gc_info(:gc_by)] += count - last
  last = count
end
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
after = GC.stat

objects = after[:total_allocated_objects] - before[:total_allocated_objects]
puts "ruby #{RUBY_VERSION}: #{n} Ractors in #{elapsed.round(2)}s"
puts "GC: #{after[:count] - before[:count]} (#{reasons}), #{objects / n} objects per Ractor"
