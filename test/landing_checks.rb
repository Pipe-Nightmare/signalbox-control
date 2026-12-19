# Run with ruby test/landing_checks.rb. No Swift build, network access or live UI.
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

Dir.chdir(File.expand_path('..', __dir__))
board = 'scripts/check-board.sh'
profiles = {
  'layout' => %w[MachineTrack],
  'runners' => %w[RunnerObservation MonitorQueue],
  'history' => %w[HistoryStrip HoldHistory],
  'devices' => %w[PhysicalDevice MachineTrack],
  'selection' => %w[Selection MenuBarMeter]
}
profiles.each do |name, extra|
  plan, status = Open3.capture2(board, '--plan', name, 'AppearanceTests')
  expected = %w[WindowLayout SlotTile Freshness Motion Fixture QueueProjection Appearance] + extra
  raise name unless status.success? && plan.lines.map(&:strip).grep(/Tests$/).sort == expected.map { |s| "#{s}Tests" }.sort
  expected.each { |s| raise s if Dir["Tests/*Tests/#{s}Tests.swift"].empty? }
  %w[dark light].each { |mode| raise name unless plan.include?("-#{mode}.png ") }
  plan.scan(%r{/Tests/Fixtures/([^\s]+)}).flatten.each { |f| raise f unless File.file?("Tests/Fixtures/#{f}") }
end
_, _, status = Open3.capture3(board, '--plan', 'unknown')
raise 'unknown profile accepted' if status.success?

steps = YAML.load_file('.github/workflows/ci.yml').fetch('jobs').fetch('test').fetch('steps')
build = steps.find { |step| step['name'] == 'Test' }
raise 'test pipeline needs pipefail' unless build['shell'] == 'bash'
save = steps.find { |step| step['uses'].to_s.start_with?('actions/cache/save@') }
["github.event_name == 'workflow_dispatch'", "github.ref == 'refs/heads/master'", 'success()'].each do |guard|
  raise "missing #{guard}" unless save.fetch('if').include?(guard)
end

scratch = File.expand_path('~/BuildDrive/scratch')
Dir.mktmpdir('landing-', Dir.exist?(scratch) ? scratch : nil) do |dir|
  FileUtils.mkdir_p("#{dir}/test")
  stub = "#{dir}/test/run.sh"
  File.write(stub, <<~'SH')
    #!/bin/bash
    echo "Cache hit"
    echo "Cache miss"
    printf '%s' "$*" > args
    exit "$EXIT"
  SH
  File.chmod(0o755, stub)
  env = {'RUNNER_TEMP' => dir, 'GITHUB_ENV' => "#{dir}/env"}
  [true, false].product([0, 65]).each do |disabled, code|
    env.update('DISABLED' => disabled.to_s, 'EXIT' => code.to_s)
    _, status = Open3.capture2(env, 'bash', '-eo', 'pipefail', '-c', build.fetch('run'), chdir: dir)
    raise 'lost test status' unless status.exitstatus == code
    args = File.read("#{dir}/args")
    raise 'unexpected cache arguments' unless disabled ? args.empty? : args.include?("COMPILATION_CACHE_CAS_PATH=#{dir}/control-cas")
  end

  report = steps.find { |step| step['id'] == 'report' }
  now = Time.now.to_i
  env.update('GITHUB_STEP_SUMMARY' => "#{dir}/summary", 'GITHUB_OUTPUT' => "#{dir}/out",
             'START' => (now - 12).to_s, 'test_start' => (now - 5).to_s, 'MATCH' => 'known-seed')
  _, status = Open3.capture2(env, 'bash', '-eo', 'pipefail', '-c', report.fetch('run'), chdir: dir)
  summary = File.read("#{dir}/summary")
  raise 'bad cache summary' unless status.success? && summary.include?('known-seed') && summary.include?('Compiler hits 1 and misses 1')
  times = summary.scan(/(\d+)s/).flatten.map(&:to_i)
  raise 'restore time lost' unless times[0] == 7 && times[2] == times[1] + 7

  # A failed verifier exports all failed attachments, retaining the original verdict.
  bin = "#{dir}/.claude/scripts"
  FileUtils.mkdir_p([bin, "#{dir}/BuildDrive/evidence"])
  {
    'build-lease-status.sh' => 'exit 0',
    'verify-app.sh' => 'mkdir -p "$SIGNALBOX_ARENA/Logs/Test/$CASE.xcresult"; exit "$EXIT"',
    'xcrun' => 'if [[ $2 == export ]]; then echo "$*" >> "$HOME/export"; else cat "$HOME/tests.json"; fi',
    'sips' => 'echo decoded > "$6"',
    'run-control.sh' => '[[ $1 == --built ]] || exit 1; echo "$*" >> "$HOME/renders"; echo png > "${!#}"'
  }.each do |name, command|
    File.write("#{bin}/#{name}", "#!/bin/bash\n#{command}\n")
    File.chmod(0o755, "#{bin}/#{name}")
  end
  env.update('HOME' => dir, 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'SIGNALBOX_ARENA' => "#{dir}/arena")
  FileUtils.mkdir_p("#{dir}/arena/Logs/Test/stale.xcresult")
  FileUtils.mkdir_p("#{dir}/scripts")
  FileUtils.cp(board, "#{dir}/#{board}")
  FileUtils.cp("#{bin}/run-control.sh", "#{dir}/scripts/")
  board = "#{dir}/#{board}"
  env.update('CASE' => 'new', 'EXIT' => '1')
  _, status = Open3.capture2(env, board, 'history')
  raise 'lost failure' unless status.exitstatus == 1
  log = File.readlines("#{dir}/export")
  raise 'wrong failure export' unless log.size == 1 && log.first.include?('new.xcresult --only-failures')

  # A green verifier still needs a case in every selected suite before capture.
  env.update('CASE' => 'empty', 'EXIT' => '0')
  File.write("#{dir}/tests.json", '{"testNodes":[]}')
  _, _, status = Open3.capture3(env, board, 'history')
  raise 'accepted zero tests' unless status.exitstatus == 2 && !File.exist?("#{dir}/renders")
  env['CASE'] = 'passed'
  plan, = Open3.capture2(env, board, '--plan', 'history')
  nodes = plan.lines.map(&:strip).grep(/Tests$/).map do |name|
    {nodeType: 'Test Case', result: 'Passed', nodeIdentifier: "#{name}/case()"}
  end
  File.write("#{dir}/tests.json", JSON.generate(testNodes: nodes))
  _, status = Open3.capture2(env, board, 'history')
  raise 'captures failed' unless status.success? && File.readlines("#{dir}/renders").size == 2
end
# B-16: both gate paths build the iPad app after the Mac app, and a failure stops the gate.
Dir.mktmpdir('pad-gate-', Dir.exist?(scratch) ? scratch : nil) do |dir|
  bin = "#{dir}/bin"
  FileUtils.mkdir_p(bin)
  stubs = {
    'xcodebuild' => 'echo "xcodebuild $*" >> "$LOG"; [[ " $* " != *" -scheme $FAIL "* ]]',
    'xcrun' => 'cat "$DEVICES"',
    'verify-app.sh' => 'echo "verify $*" >> "$LOG"; [[ " $* " != *" --scheme $FAIL "* && ( $FAIL != SignalboxControl || " $* " == *" --scheme "* ) ]]'
  }
  stubs.each do |name, command|
    File.write("#{bin}/#{name}", "#!/bin/bash\n#{command}\n")
    File.chmod(0o755, "#{bin}/#{name}")
  end
  pad = {devices: {'com.apple.CoreSimulator.SimRuntime.iOS-27-2' => [
    {name: 'iPhone 17', udid: 'PHONE', isAvailable: true},
    {name: 'iPad Air 13-inch (M3)', udid: 'PAD', isAvailable: true}
  ]}}
  File.write("#{dir}/pad.json", JSON.generate(pad))
  File.write("#{dir}/none.json", JSON.generate(devices: {}))
  run = lambda do |home, devices, fail = 'none'|
    File.write("#{dir}/log", '')
    env = {'HOME' => home, 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'LOG' => "#{dir}/log",
           'DEVICES' => "#{dir}/#{devices}.json", 'FAIL' => fail}
    _, _, status = Open3.capture3(env, 'test/run.sh', 'EXTRA=1')
    [status.exitstatus, File.readlines("#{dir}/log").map(&:strip)]
  end
  # Anywhere without the private verifier: test on the newest iPad simulator, else build.
  code, log = run.call(dir, 'pad')
  raise 'no iPad test' unless code == 0 && log.size == 2 && log[0].include?('-scheme SignalboxControl -destination platform=macOS') &&
                              log[1].start_with?('xcodebuild test') && log[1].include?('-scheme SignalboxControlPad -destination platform=iOS Simulator,id=PAD EXTRA=1')
  code, log = run.call(dir, 'none')
  raise 'no iPad build' unless code == 0 && log.size == 2 &&
                               log[1].start_with?('xcodebuild build') && log[1].include?('-scheme SignalboxControlPad -destination generic/platform=iOS Simulator EXTRA=1')
  code, log = run.call(dir, 'pad', 'SignalboxControlPad')
  raise 'lost iPad failure' unless code != 0 && log.size == 2
  code, log = run.call(dir, 'pad', 'SignalboxControl')
  raise 'iPad ran after a Mac failure' unless code != 0 && log.size == 1
  # The maintainer's machines: verify-app.sh for the Mac app, then for the iPad app.
  FileUtils.mkdir_p("#{dir}/home/.claude/scripts")
  FileUtils.cp("#{bin}/verify-app.sh", "#{dir}/home/.claude/scripts/")
  code, log = run.call("#{dir}/home", 'pad')
  raise 'no verified iPad stage' unless code == 0 && log.size == 2 && log[0].end_with?('--platform macos EXTRA=1') &&
                                        log[1].end_with?('--scheme SignalboxControlPad --platform ios --skip-package')
  code, log = run.call("#{dir}/home", 'pad', 'SignalboxControlPad')
  raise 'lost verified iPad failure' unless code != 0 && log.size == 2
  code, log = run.call("#{dir}/home", 'pad', 'SignalboxControl')
  raise 'iPad verified after a Mac failure' unless code != 0 && log.size == 1
end
puts 'Board plans, attachment export, CI test status and the iPad gate stage passed'
