# Ractor::Port#send(obj, move: true) と #receive にかかる時間を、送るオブジェクトの形ごとに測る
#
#   ruby load/bench_ractor_move.rb                        # 実行した Ruby だけで測る
#   ruby load/bench_ractor_move.rb A=/path/ruby B=/path/ruby   # 複数の Ruby を交互に 7 回ずつ実行し、中央値を並べる
#
# 環境変数: TOTAL（1 条件で作るオブジェクト数の目安）、ROUNDS、RUBY_FLAGS（例: --yjit）
Warning[:experimental] = false

Point = Class.new { def initialize(a, b, c) = (@a = a; @b = b; @c = c) }
Message = Class.new { def initialize(*v) = (@a, @b, @c, @d, @e, @f, @g, @h = v) }

SHAPES = {
  'String 1 個' => [1, -> { +'x' }],
  'Object 1 個（ivar 3 個）' => [1, -> { Point.new(1, 2, 3) }],
  'Object + Hash + 文字列 5 個' => [8, -> { Message.new(+'a', +'b', +'c', +'d', nil, { 'k' => [+'e'] }, nil, false) }],
  'Array + String 15 個' => [16, -> { Array.new(15) { +'x' } }],
  'Array + String 99 個' => [100, -> { Array.new(99) { +'x' } }],
  'Array + Object 20 個' => [21, -> { Array.new(20) { Point.new(1, 2, 3) } }]
}.freeze

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# 1 メッセージあたりの send と receive の時間（us）。5 回のうち最小の値
def measure(size, make)
  n = [Integer(ENV['TOTAL'] || 60_000) / [size, 4].max, 50].max
  port = Ractor::Port.new
  runs = Array.new(5) do
    objs = Array.new(n) { make.call }
    GC.start
    a = now
    objs.each { |o| port.send(o, move: true) }
    b = now
    n.times { port.receive }
    [b - a, now - b].map { |t| t * 1e6 / n }
  end
  runs.transpose.map(&:min)
end

if ARGV.empty?
  SHAPES.each { |label, (size, make)| puts [label, *measure(size, make).map { |t| t.round(4) }].join("\t") }
  exit
end

rubies = ARGV.to_h { |a| a.split('=', 2) }
results = Hash.new { |h, k| h[k] = Hash.new { |g, j| g[j] = [] } }
Integer(ENV['ROUNDS'] || 7).times do
  rubies.to_a.shuffle.each do |name, path|
    IO.popen([path, *ENV['RUBY_FLAGS'].to_s.split, __FILE__], &:read).each_line(chomp: true) do |line|
      label, *times = line.split("\t")
      results[label][name] << times.map(&:to_f)
    end
  end
end

median = ->(v) { v.sort[v.size / 2] }
{ '合計' => :sum, 'send' => :first, 'receive' => :last }.each do |title, pick|
  puts "#{title}（us/メッセージ。括弧内は最小〜最大）", '', "| 送るもの | #{rubies.keys.join(' | ')} |", "|---|#{'---|' * rubies.size}"
  results.each do |label, by_ruby|
    cells = rubies.keys.map { |name| by_ruby[name].map(&pick).then { |v| [median[v], *v.minmax] }.map { |t| format('%.3f', t) } }
    puts "| #{label} | #{cells.map { |mid, min, max| "#{mid}（#{min}〜#{max}）" }.join(' | ')} |"
  end
  puts
end
