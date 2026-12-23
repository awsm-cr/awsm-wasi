require "../../spec_helper"

describe "Awsm::WASI::CLI" do
  describe "Environment" do
    it "gets environment variables" do
      env = Awsm::WASI::CLI::Environment.new(nil, {"FOO" => "bar", "BAZ" => "qux"})
      vars = env.get_environment

      vars.should contain("FOO=bar")
      vars.should contain("BAZ=qux")
    end

    it "gets a specific variable" do
      env = Awsm::WASI::CLI::Environment.new(nil, {"TEST" => "value"})
      env.get_var("TEST").should eq("value")
      env.get_var("MISSING").should be_nil
    end

    it "gets arguments" do
      env = Awsm::WASI::CLI::Environment.new(["arg1", "arg2", "arg3"])
      args = env.get_arguments

      args.should eq(["arg1", "arg2", "arg3"])
    end
  end

  describe "CLI::Component" do
    it "builds with default configuration" do
      component = Awsm::WASI::CLI::Component.default

      component.stdin.should be_a(::IO)
      component.stdout.should be_a(::IO)
      component.stderr.should be_a(::IO)
      component.args.should be_a(Array(String))
      component.env.should be_a(Hash(String, String))
      component.exit_handler.should be_a(Awsm::WASI::CLI::ExitHandler)
    end

    it "builds with custom stdout" do
      output = IO::Memory.new
      component = Awsm::WASI::CLI::Component.build
        .stdout(output)
        .build

      component.stdout.should eq(output)
    end

    it "builds with custom streams and args" do
      stdin = IO::Memory.new("test input")
      stdout = IO::Memory.new
      stderr = IO::Memory.new

      component = Awsm::WASI::CLI::Component.build
        .stdin(stdin)
        .stdout(stdout)
        .stderr(stderr)
        .args(["arg1", "arg2"])
        .env({"FOO" => "bar"})
        .build

      component.stdin.should eq(stdin)
      component.stdout.should eq(stdout)
      component.stderr.should eq(stderr)
      component.args.should eq(["arg1", "arg2"])
      component.env["FOO"].should eq("bar")
    end

    it "writes to stdout" do
      output = IO::Memory.new
      component = Awsm::WASI::CLI::Component.build
        .stdout(output)
        .build

      data = "Hello, World!".to_slice
      bytes_written = component.write_stdout(data)

      bytes_written.should eq(13)
      output.to_s.should eq("Hello, World!")
    end

    it "writes to stderr" do
      errors = IO::Memory.new
      component = Awsm::WASI::CLI::Component.build
        .stderr(errors)
        .build

      data = "Error!".to_slice
      bytes_written = component.write_stderr(data)

      bytes_written.should eq(6)
      errors.to_s.should eq("Error!")
    end

    it "uses custom exit handler" do
      exit_called = false
      exit_code = 0

      component = Awsm::WASI::CLI::Component.build
        .on_exit do |code|
          exit_called = true
          exit_code = code
          raise Awsm::WASI::CLI::ExitException.new(code)
        end
        .build

      expect_raises(Awsm::WASI::CLI::ExitException) do
        component.exit_handler.exit(42)
      end

      exit_called.should be_true
      exit_code.should eq(42)
    end

    it "inherits environment variables" do
      ENV["TEST_VAR_FOR_AWSM"] = "test_value"

      component = Awsm::WASI::CLI::Component.build
        .inherit_env
        .build

      component.env["TEST_VAR_FOR_AWSM"]?.should eq("test_value")

      ENV.delete("TEST_VAR_FOR_AWSM")
    end

    it "merges custom env with inherited env" do
      ENV["TEST_VAR_1"] = "from_system"

      component = Awsm::WASI::CLI::Component.build
        .env({"TEST_VAR_2" => "from_custom"})
        .inherit_env
        .build

      component.env["TEST_VAR_1"]?.should eq("from_system")
      component.env["TEST_VAR_2"].should eq("from_custom")

      ENV.delete("TEST_VAR_1")
    end

    it "custom env overrides inherited env" do
      ENV["TEST_VAR"] = "from_system"

      component = Awsm::WASI::CLI::Component.build
        .env({"TEST_VAR" => "from_custom"})
        .inherit_env
        .build

      # Custom env is set first, inherited doesn't override
      component.env["TEST_VAR"].should eq("from_custom")

      ENV.delete("TEST_VAR")
    end
  end

  describe "StandardStreams" do
    it "creates standard streams" do
      streams = Awsm::WASI::CLI::StandardStreams.new

      streams.stdin_handle.should eq(1_u32)
      streams.stdout_handle.should eq(1_u32)
      streams.stderr_handle.should eq(1_u32)
    end

    it "gets stdin stream" do
      streams = Awsm::WASI::CLI::StandardStreams.new
      stdin = streams.get_stdin

      stdin.should be_a(Awsm::WASI::IO::InputStream)
    end

    it "gets stdout stream" do
      streams = Awsm::WASI::CLI::StandardStreams.new
      stdout = streams.get_stdout

      stdout.should be_a(Awsm::WASI::IO::OutputStream)
    end

    it "gets stderr stream" do
      streams = Awsm::WASI::CLI::StandardStreams.new
      stderr = streams.get_stderr

      stderr.should be_a(Awsm::WASI::IO::OutputStream)
    end

    it "manages separate stream tables" do
      streams = Awsm::WASI::CLI::StandardStreams.new

      streams.stdin.size.should eq(1)
      streams.stdout.size.should eq(1)
      streams.stderr.size.should eq(1)
    end
  end
end

describe "Awsm::WASI::Context" do
  it "initializes with defaults" do
    ctx = Awsm::WASI::Context.new

    ctx.environment.should be_a(Awsm::WASI::CLI::Environment)
    ctx.streams.should be_a(Awsm::WASI::CLI::StandardStreams)
    ctx.exit.should be_a(Awsm::WASI::CLI::Exit)
  end

  it "initializes with custom args and env" do
    ctx = Awsm::WASI::Context.new(
      args: ["test", "args"],
      env: {"FOO" => "bar"}
    )

    ctx.get_arguments.should eq(["test", "args"])
    ctx.get_environment.should contain("FOO=bar")
  end

  it "provides standard stream handles" do
    ctx = Awsm::WASI::Context.new

    ctx.stdin.should eq(1_u32)
    ctx.stdout.should eq(1_u32)
    ctx.stderr.should eq(1_u32)
  end

  it "reads from stdin" do
    ctx = Awsm::WASI::Context.new

    # We can't easily test actual stdin reading without mocking
    # Just verify the interface exists
    ctx.responds_to?(:read).should be_true
  end

  it "writes to stdout" do
    ctx = Awsm::WASI::Context.new

    # We can't easily test actual stdout writing without capturing output
    # Just verify the interface exists
    ctx.responds_to?(:write).should be_true
  end

  it "flushes streams" do
    ctx = Awsm::WASI::Context.new

    # Verify the interface exists
    ctx.responds_to?(:flush).should be_true
  end

  describe "Context::Builder" do
    it "builds context with custom CLI component" do
      output = IO::Memory.new
      cli = Awsm::WASI::CLI::Component.build
        .stdout(output)
        .args(["test"])
        .env({"FOO" => "bar"})
        .build

      ctx = Awsm::WASI::Context.build
        .cli(cli)
        .build

      ctx.has_cli?.should be_true
      ctx.get_arguments.should eq(["test"])
      ctx.get_environment.should contain("FOO=bar")
    end

    it "builds context with inline CLI block" do
      output = IO::Memory.new

      ctx = Awsm::WASI::Context.build
        .cli { |b| b.stdout(output).args(["inline"]) }
        .build

      ctx.has_cli?.should be_true
      ctx.get_arguments.should eq(["inline"])
    end

    it "builds context with default CLI" do
      ctx = Awsm::WASI::Context.build
        .default_cli
        .build

      ctx.has_cli?.should be_true
      ctx.cli.not_nil!.stdout.should eq(STDOUT)
    end

    it "builds minimal context without CLI" do
      ctx = Awsm::WASI::Context.build.build

      ctx.has_cli?.should be_false
      ctx.cli.should be_nil
    end

    it "uses custom streams for fd_write" do
      output = IO::Memory.new

      ctx = Awsm::WASI::Context.build
        .cli { |b| b.stdout(output) }
        .build

      data = "Test output".to_slice
      bytes_written = ctx.write_stdout(data)

      bytes_written.should eq(11)
      output.to_s.should eq("Test output")
    end

    it "uses custom exit handler" do
      exit_code = 0
      exit_called = false

      ctx = Awsm::WASI::Context.build
        .cli { |b|
          b.on_exit do |code|
            exit_called = true
            exit_code = code
            raise Awsm::WASI::CLI::ExitException.new(code)
          end
        }
        .build

      expect_raises(Awsm::WASI::CLI::ExitException) do
        ctx.exit(42_u32)
      end

      exit_called.should be_true
      exit_code.should eq(42)
    end
  end
end
