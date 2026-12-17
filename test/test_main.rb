# frozen_string_literal: true

# ─── Coverage (must start before loading main.rb) ─────────────────────────────
unless defined?(Coverage) && Coverage.running?
  require 'coverage'
  Coverage.start
end

# ─── Dependencies ─────────────────────────────────────────────────────────────
require 'rspec'
require 'rspec/core/formatters/base_formatter'
require 'open3'
require 'fileutils'
require 'tmpdir'
require 'json'

MAIN_RB      = File.expand_path('../main.rb', __dir__)
PROJECT_ROOT = File.dirname(MAIN_RB)

require MAIN_RB

# ─── Custom Formatter ─────────────────────────────────────────────────────────
class ReadableFormatter < RSpec::Core::Formatters::BaseFormatter
  RSpec::Core::Formatters.register(
    self,
    :example_group_started,
    :example_group_finished,
    :example_passed,
    :example_failed,
    :example_pending,
    :dump_summary
  )

  PASS  = "\e[32;1m[ PASS ]\e[0m"
  FAIL  = "\e[31;1m[ FAIL ]\e[0m"
  ERROR = "\e[31;1m[ERROR ]\e[0m"
  SKIP  = "\e[33;1m[ SKIP ]\e[0m"

  DIVIDER     = "\e[90m#{'─' * 72}\e[0m"
  DIVIDER_FAT = "\e[90m#{'═' * 72}\e[0m"

  def initialize(output)
    super
    @depth    = 0
    @failures = []
    @counts   = { passed: 0, failed: 0, pending: 0 }
  end

  # Top-level describe groups cycle through distinct colors
  GROUP_COLORS = [
    "\e[34;1m",  # bold blue
    "\e[35;1m",  # bold magenta
    "\e[36;1m",  # bold cyan
    "\e[33;1m",  # bold yellow
  ].freeze

  def example_group_started(notification)
    group = notification.group
    if group.parent_groups.size <= 1
      output.puts if @depth.zero?
      color = GROUP_COLORS[@depth % GROUP_COLORS.size]
      output.puts "  #{color}#{group.description}\e[0m"
    else
      output.puts "    #{'  ' * (@depth - 1)}\e[90m▸ \e[0m\e[37m#{group.description}\e[0m"
    end
    @depth += 1
  end

  def example_group_finished(_notification)
    @depth -= 1 if @depth > 0
  end

  def example_passed(notification)
    @counts[:passed] += 1
    print_example(PASS, notification.example)
  end

  def example_failed(notification)
    @counts[:failed] += 1
    ex    = notification.example
    exc   = ex.execution_result.exception
    badge = exc.is_a?(RSpec::Expectations::ExpectationNotMetError) ? FAIL : ERROR
    print_example(badge, ex)
    @failures << notification
  end

  def example_pending(notification)
    @counts[:pending] += 1
    ex = notification.example
    output.puts "    #{'  ' * [0, @depth - 1].max}#{SKIP}  #{ex.description}"
  end

  def dump_summary(notification)
    output.puts
    output.puts DIVIDER_FAT

    unless @failures.empty?
      output.puts "\n  \e[1;31mFailures:\e[0m\n"
      @failures.each_with_index do |n, i|
        ex  = n.example
        exc = ex.execution_result.exception
        output.puts "  \e[1m#{i + 1}) #{ex.full_description}\e[0m"
        exc.message.lines.first(6).each do |line|
          output.puts "     \e[31m#{line.rstrip}\e[0m"
        end
        output.puts "     \e[90m# #{ex.location}\e[0m"
        output.puts
      end
      output.puts DIVIDER
    end

    t   = notification.examples.size
    p   = @counts[:passed]
    f   = @counts[:failed]
    s   = @counts[:pending]
    sec = format('%.3fs', notification.duration)

    parts = ["\e[32m#{p} passed\e[0m"]
    parts << "\e[31m#{f} failed\e[0m"  if f > 0
    parts << "\e[33m#{s} pending\e[0m" if s > 0

    overall = f.zero? ? "\e[32;1m✔  All #{t} tests passed\e[0m" : "\e[31;1m✖  #{f} of #{t} tests failed\e[0m"
    output.puts "\n  #{overall}"
    output.puts "  #{parts.join('  |  ')}  \e[90m(#{sec})\e[0m"
    output.puts DIVIDER_FAT
  end

  private

  def print_example(badge, example)
    indent = '  ' * [0, @depth - 1].max
    time   = format('%.3fs', example.execution_result.run_time)
    output.puts "    #{indent}#{badge}  #{example.description}  \e[90m(#{time})\e[0m"
  end
end

# ─── Helpers ──────────────────────────────────────────────────────────────────

# Required inputs in the order main.rb reads them.
REQUIRED_ENV_VARS = %w[
  AC_AZURE_ORG_NAME
  AC_AZURE_PROJECT_NAME
  AC_AZURE_REPO_NAME
  AC_AZURE_BASE_URL
  AC_AZURE_API_VERSION
  AC_AZURE_API_KEY
  AC_PULL_NUMBER
  AC_DETEKT_FILE_PATH
  AC_BUILD_PROFILE_ID
  AC_DOMAIN_NAME
].freeze

# Run main.rb in a subprocess with the given ENV hash.
# Every required variable is unset (nil) unless the caller provides it, so the
# ambient environment cannot leak into the missing-variable tests.
def run_main(env = {})
  clean_env = REQUIRED_ENV_VARS.to_h { |k| [k, nil] }.merge(env)
  Open3.capture3(clean_env, "ruby #{MAIN_RB}")
end

# Set the globals main.rb normally fills from ENV at startup.
def set_azure_globals(base_url: 'https://dev.azure.com')
  $organization_name    = 'my-org'
  $project_name         = 'my-project'
  $repository           = 'my-repo'
  $base_url             = base_url
  $azure_api_version    = '7.1'
  $basic_token          = 'Basic dGVzdA=='
  $ac_pr_number         = '42'
  $ac_build_profile_url = 'https://my.appcircle.io/build/detail/profile-1'
end

# A Net::HTTP stand-in that records the request instead of sending it.
def stub_http(code:, message: 'OK')
  http     = double('Net::HTTP')
  response = double('response', code: code.to_s, message: message)
  sent     = {}
  allow(Net::HTTP).to receive(:new) do |host, port|
    sent[:host] = host
    sent[:port] = port
    http
  end
  allow(http).to receive(:use_ssl=) { |v| sent[:use_ssl] = v }
  allow(http).to receive(:request) do |req|
    sent[:request] = req
    response
  end
  sent
end

# Minimal stand-ins for the Nokogiri nodes main.rb reads, so the tests do not
# need the nokogiri gem.
def text_node(text)
  double('node', text: text)
end

def metrics_heading_with(items)
  list = double('ul', css: items.map { |t| text_node(t) })
  double('h2', next_element: list)
end

def detekt_doc(metrics: nil, complexity: nil, findings: nil)
  doc = double('doc')
  allow(doc).to receive(:at).with('h2:contains("Metrics")').and_return(metrics)
  allow(doc).to receive(:at).with('h2:contains("Complexity Report")').and_return(complexity)
  allow(doc).to receive(:at_xpath)
    .with('//h2[text()="Findings"]/following-sibling::div')
    .and_return(findings)
  doc
end

# ─── Tests ────────────────────────────────────────────────────────────────────

RSpec.describe '#get_env_variable' do
  around do |example|
    old = ENV['_TEST_VAR']
    example.run
    ENV['_TEST_VAR'] = old
  end

  before { allow($stderr).to receive(:write) }

  it 'returns the value when the key is set' do
    ENV['_TEST_VAR'] = 'hello'
    expect(get_env_variable('_TEST_VAR')).to eq('hello')
  end

  it 'aborts with the key name when the key is missing' do
    ENV.delete('_TEST_VAR')
    expect { get_env_variable('_TEST_VAR') }.to raise_error(SystemExit) { |e|
      expect(e.status).to eq(1)
      expect(e.message).to eq('Missing _TEST_VAR.')
    }
  end

  it 'aborts when the value is an empty string' do
    ENV['_TEST_VAR'] = ''
    expect { get_env_variable('_TEST_VAR') }.to raise_error(SystemExit, 'Missing _TEST_VAR.')
  end
end

# ─────────────────────────────────────────────────────────────────────────────

RSpec.describe '#extract_total_findings' do
  after { $doc_detekt = nil }

  it 'returns the total number of findings' do
    $doc_detekt = detekt_doc(findings: text_node("Total: 7\nother text"))
    expect(extract_total_findings).to eq(7)
  end

  it 'strips thousands separators' do
    $doc_detekt = detekt_doc(findings: text_node('Total: 1,234'))
    expect(extract_total_findings).to eq(1234)
  end

  it 'returns 0 when the report has zero findings' do
    $doc_detekt = detekt_doc(findings: text_node('Total: 0'))
    expect(extract_total_findings).to eq(0)
  end

  it "raises when the 'Findings' section is missing" do
    $doc_detekt = detekt_doc(findings: nil)
    expect { extract_total_findings }.to raise_error(RuntimeError, /'Findings' section/)
  end

  it "raises when the Findings section has no 'Total:' line" do
    $doc_detekt = detekt_doc(findings: text_node(''))
    expect { extract_total_findings }.to raise_error(RuntimeError, /Total: <number>/)
  end
end

# ─────────────────────────────────────────────────────────────────────────────

RSpec.describe '#extract_metrics_and_complexity' do
  before { set_azure_globals }
  after  { $doc_detekt = nil }

  context 'when the Metrics and Complexity Report headings exist' do
    before do
      $doc_detekt = detekt_doc(
        metrics: metrics_heading_with(['12 number of properties', '3 number of classes']),
        complexity: double('h2')
      )
    end

    let(:message) { extract_metrics_and_complexity(5) }

    it 'starts with the summary title' do
      expect(message).to start_with('#Summary based on Detekt results run from Appcircle:')
    end

    it 'lists every metric item' do
      expect(message).to include("\n- 12 number of properties")
      expect(message).to include("\n- 3 number of classes")
    end

    it 'includes the findings total' do
      expect(message).to include("## :flashlight: Findings:\n\n- Total: 5")
    end

    it 'includes the Appcircle build link' do
      expect(message).to end_with("\n- https://my.appcircle.io/build/detail/profile-1")
    end
  end

  context 'when the Metrics list is empty' do
    it 'still builds the message without metric items' do
      $doc_detekt = detekt_doc(metrics: metrics_heading_with([]))
      message = extract_metrics_and_complexity(1)
      expect(message).to include(" ## :bar_chart: Metrics:\n\n\n## :flashlight: Findings:")
    end
  end

  context 'when neither heading exists' do
    it 'returns the not-found message' do
      $doc_detekt = detekt_doc
      expect(extract_metrics_and_complexity(3)).to eq('Metrics and Complexity Report headings not found.')
    end
  end

  context 'when only the Complexity Report heading exists' do
    it "raises about the missing 'Metrics' list" do
      $doc_detekt = detekt_doc(complexity: double('h2'))
      expect { extract_metrics_and_complexity(3) }.to raise_error(RuntimeError, /'Metrics' list/)
    end
  end

  context 'when the Metrics heading has no following element' do
    it "raises about the missing 'Metrics' list" do
      $doc_detekt = detekt_doc(metrics: double('h2', next_element: nil))
      expect { extract_metrics_and_complexity(3) }.to raise_error(RuntimeError, /'Metrics' list/)
    end
  end
end

# ─────────────────────────────────────────────────────────────────────────────

RSpec.describe '#add_comment_to_pr' do
  before do
    set_azure_globals
    allow($stdout).to receive(:puts)
    allow($stderr).to receive(:write)
  end

  context 'when Azure DevOps answers 200' do
    let!(:sent) { stub_http(code: 200) }

    before { add_comment_to_pr('Some findings') }

    it 'posts to the pull request threads endpoint' do
      req = sent[:request]
      expect(req).to be_a(Net::HTTP::Post)
      expect(req.uri.to_s).to eq(
        'https://dev.azure.com/my-org/my-project/_apis/git/repositories/my-repo/pullRequests/42/threads?api-version=7.1'
      )
      expect(sent[:host]).to eq('dev.azure.com')
      expect(sent[:port]).to eq(443)
      expect(sent[:use_ssl]).to be(true)
    end

    it 'sends the auth and content-type headers' do
      expect(sent[:request]['Authorization']).to eq('Basic dGVzdA==')
      expect(sent[:request]['Content-Type']).to eq('application/json')
    end

    it 'sends the message as the comment content' do
      expect(JSON.parse(sent[:request].body)).to eq('comments' => [{ 'content' => 'Some findings' }])
    end

    it 'prints a success message' do
      expect($stdout).to have_received(:puts).with('Comment added to PR #42 successfully.')
    end
  end

  context 'when the message is nil' do
    it 'sends a null comment content' do
      sent = stub_http(code: 200)
      add_comment_to_pr(nil)
      expect(JSON.parse(sent[:request].body)).to eq('comments' => [{ 'content' => nil }])
    end
  end

  context 'when Azure DevOps answers with an error' do
    it 'aborts with the response message' do
      stub_http(code: 401, message: 'Unauthorized')
      expect { add_comment_to_pr('Some findings') }.to raise_error(SystemExit) { |e|
        expect(e.status).to eq(1)
        expect(e.message).to include('Error adding comment to PR #42.')
        expect(e.message).to include('Response message: Unauthorized')
      }
    end
  end
end

# ─────────────────────────────────────────────────────────────────────────────

RSpec.describe '#change_status' do
  before do
    set_azure_globals
    allow($stdout).to receive(:puts)
    allow($stderr).to receive(:write)
  end

  context 'when Azure DevOps answers 200' do
    let!(:sent) { stub_http(code: 200) }

    before { change_status('Errors should be fixed.', 'failed') }

    it 'posts to the pull request statuses endpoint' do
      req = sent[:request]
      expect(req).to be_a(Net::HTTP::Post)
      expect(req.uri.to_s).to eq(
        'https://dev.azure.com/my-org/my-project/_apis/git/repositories/my-repo/pullRequests/42/statuses?api-version=7.1'
      )
      expect(sent[:use_ssl]).to be(true)
    end

    it 'sends the auth and content-type headers' do
      expect(sent[:request]['Authorization']).to eq('Basic dGVzdA==')
      expect(sent[:request]['Content-Type']).to eq('application/json')
    end

    it 'sends the state and description' do
      expect(JSON.parse(sent[:request].body)).to eq(
        'context'     => { 'genre' => '', 'name' => 'Success' },
        'state'       => 'failed',
        'description' => 'Errors should be fixed.'
      )
    end

    it 'prints a success message' do
      expect($stdout).to have_received(:puts).with('Status changed to PR #42 successfully.')
    end
  end

  context 'when the message and state are nil' do
    it 'sends null state and description' do
      sent = stub_http(code: 200)
      change_status(nil, nil)
      body = JSON.parse(sent[:request].body)
      expect(body['state']).to be_nil
      expect(body['description']).to be_nil
    end
  end

  context 'when Azure DevOps answers with an error' do
    it 'aborts with the response message' do
      stub_http(code: 500, message: 'Internal Server Error')
      expect { change_status('msg', 'failed') }.to raise_error(SystemExit) { |e|
        expect(e.status).to eq(1)
        expect(e.message).to include('Error changing status to PR #42.')
        expect(e.message).to include('Response message: Internal Server Error')
      }
    end
  end
end

# ─────────────────────────────────────────────────────────────────────────────

RSpec.describe 'ENV validation' do
  REQUIRED_ENV_VARS.each_with_index do |key, index|
    # Every variable read before this one gets a dummy value, so the script
    # reaches the check for `key` and stops there.
    earlier = REQUIRED_ENV_VARS.first(index).to_h { |k| [k, "dummy-#{k.downcase}"] }

    context "#{key} is missing" do
      it 'exits non-zero with a Missing message' do
        _out, err, status = run_main(earlier)
        expect(status.exitstatus).not_to eq(0)
        expect(err).to include("Missing #{key}.")
      end
    end

    context "#{key} is empty string" do
      it 'exits non-zero with a Missing message' do
        _out, err, status = run_main(earlier.merge(key => ''))
        expect(status.exitstatus).not_to eq(0)
        expect(err).to include("Missing #{key}.")
      end
    end
  end

  context 'AC_DETEKT_FILE_PATH points to a file that does not exist' do
    it 'exits non-zero before calling Azure DevOps' do
      Dir.mktmpdir('detekt_env_test') do |tmpdir|
        env = REQUIRED_ENV_VARS.to_h { |k| [k, "dummy-#{k.downcase}"] }
        env['AC_DETEKT_FILE_PATH'] = File.join(tmpdir, 'missing-detekt.html')
        out, _err, status = run_main(env)
        expect(status.exitstatus).not_to eq(0)
        expect(out).not_to include('Add comments to PR started')
      end
    end
  end
end

# ─── Coverage Report ──────────────────────────────────────────────────────────
def print_coverage_report
  return unless defined?(Coverage) && Coverage.running?

  result = begin
    Coverage.result(stop: false, clear: false)
  rescue ArgumentError
    Coverage.result
  end

  main_path = result.keys.find { |p| p&.end_with?('main.rb') }
  return puts("\nCoverage: main.rb not found in results") unless main_path

  data      = result[main_path]
  lines     = data.each_with_index.reject { |c, _| c.nil? }
  total     = lines.size
  covered   = lines.count { |c, _| c.to_i > 0 }
  pct       = total.positive? ? (covered * 100.0 / total).round(1) : 100.0
  uncovered = lines.select { |c, _| c.to_i == 0 }.map { |_, i| i + 1 }

  color = pct == 100 ? "\e[32;1m" : pct >= 80 ? "\e[33m" : "\e[31m"
  bar_filled = (pct / 5).round
  bar = "\e[32m" + '█' * bar_filled + "\e[90m" + '░' * (20 - bar_filled) + "\e[0m"

  puts "\n\e[90m#{'═' * 72}\e[0m"
  puts '  Coverage Report'
  puts "\e[90m#{'─' * 72}\e[0m"
  puts "  main.rb  #{bar}  #{color}#{pct}%\e[0m  (#{covered}/#{total} lines)"
  if uncovered.any? && uncovered.size <= 20
    puts "  Uncovered lines: \e[90m#{uncovered.join(', ')}\e[0m"
  elsif uncovered.any?
    puts "  Uncovered lines: \e[90m#{uncovered.first(15).join(', ')} … (+#{uncovered.size - 15} more)\e[0m"
  end
  puts "\e[90m#{'═' * 72}\e[0m"
end

# ─── Runner ───────────────────────────────────────────────────────────────────
if __FILE__ == $PROGRAM_NAME
  RSpec.configure do |config|
    config.add_formatter ReadableFormatter
    config.color        = true
    config.order        = :defined
  end

  exit_code = RSpec::Core::Runner.run(['--order', 'defined'])
  print_coverage_report
  exit exit_code
end
