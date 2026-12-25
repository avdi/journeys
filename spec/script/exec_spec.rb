# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "script/exec" do # rubocop:disable RSpec/DescribeClass
  let(:script) { File.expand_path("../../script/exec", __dir__) }
  let(:bin) { Dir.mktmpdir }
  let(:cleared) do
    { "JOURNEYS_ENV" => nil, "SCRIPT_EXEC_ACTIVE" => nil, "SCRIPT_EXEC_BYPASS" => nil,
      "SCRIPT_EXEC_NO_START" => nil, "DEVCONTAINER" => nil, "CI" => nil,
      "SCRIPT_EXEC_CONTAINER_MARKER" => "/nonexistent" }
  end

  after { FileUtils.remove_entry(bin) }

  def run(*command, env: {}, chdir: Dir.pwd)
    Open3.capture3(cleared.merge(env), script, *command, chdir:)
  end

  def fake_docker(body)
    path = File.join(bin, "docker")
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
    { "PATH" => "#{bin}:#{ENV.fetch("PATH")}" }
  end

  it "asks for a command when given none" do
    _out, _err, status = run
    expect(status.exitstatus).to eq(64)
  end

  it "runs a nested call unchanged, without docker" do
    out, = run("sh", "-c", "echo $JOURNEYS_ENV.", env: fake_docker("exit 1").merge("SCRIPT_EXEC_ACTIVE" => "1"))
    expect(out).to eq(".\n")
  end

  it "counts only 1 for a marker" do
    out, = run("sh", "-c", "echo $SCRIPT_EXEC_ACTIVE", env: { "SCRIPT_EXEC_ACTIVE" => "true", "JOURNEYS_ENV" => "native" })
    expect(out).to eq("1\n")
  end

  it "says so on a bypass" do
    out, err, = run("echo", "hi", env: { "SCRIPT_EXEC_BYPASS" => "1" })
    expect([out, err]).to eq(["hi\n", "script/exec: bypass\n"])
  end

  it "establishes a native environment and passes the exit status through" do
    out, _err, status = run("FOO=bar", "sh", "-c", "echo $JOURNEYS_ENV $SCRIPT_EXEC_ACTIVE $FOO; exit 3",
                            env: { "JOURNEYS_ENV" => "native" })
    expect([out, status.exitstatus]).to eq(["native 1 bar\n", 3])
  end

  it "refuses to start a container under SCRIPT_EXEC_NO_START" do
    _out, err, status = run("true", env: fake_docker("exit 0").merge("SCRIPT_EXEC_NO_START" => "1"))
    expect([status.exitstatus, err]).to match([69, /no devcontainer is running/])
  end

  it "re-enters through script/exec in the container at the mapped directory" do
    docker = fake_docker('case $1 in ps) echo abc123 ;; *) echo "$@" ;; esac')
    out, = run("RAILS_ENV=test", "true", env: docker, chdir: File.dirname(script))
    checkout = File.basename(File.expand_path("..", File.dirname(script)))
    expect(out).to eq("exec -i -u user -w /workspaces/#{checkout}/script abc123 env " \
                      "/workspaces/#{checkout}/script/exec RAILS_ENV=test true\n")
  end

  it "refuses a working directory the container does not mount" do
    _out, _err, status = run("true", env: fake_docker("echo abc123"), chdir: "/tmp")
    expect(status.exitstatus).to eq(65)
  end
end
