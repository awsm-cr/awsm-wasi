require "../../../spec_helper"

describe Awsm::WASI::Preview2::Context do
  describe ".new" do
    it "creates a context with default values" do
      context = Awsm::WASI::Preview2::Context.new

      context.args.should be_empty
      context.env.should be_empty
      context.initial_cwd.should be_nil
      context.stdin_handle.should be_a(UInt32)
      context.stdout_handle.should be_a(UInt32)
      context.stderr_handle.should be_a(UInt32)
    end

    it "creates a context with custom args and env" do
      args = ["arg1", "arg2"]
      env = {"FOO" => "bar", "BAZ" => "qux"}

      context = Awsm::WASI::Preview2::Context.new(args: args, env: env)

      context.args.should eq(args)
      context.env.should eq(env)
    end

    it "creates a context with initial_cwd" do
      context = Awsm::WASI::Preview2::Context.new(initial_cwd: "/some/path")

      context.initial_cwd.should eq("/some/path")
    end
  end

  describe "Builder" do
    it "builds a context with fluent interface" do
      stdin_io = IO::Memory.new("input")
      stdout_io = IO::Memory.new
      stderr_io = IO::Memory.new

      context = Awsm::WASI::Preview2::Context.build
        .args(["arg1", "arg2"])
        .env({"FOO" => "bar"})
        .stdin(stdin_io)
        .stdout(stdout_io)
        .stderr(stderr_io)
        .initial_cwd("/tmp")
        .build

      context.args.should eq(["arg1", "arg2"])
      context.env.should eq({"FOO" => "bar"})
      context.initial_cwd.should eq("/tmp")
    end

    it "supports inherit_env" do
      ENV["TEST_VAR"] = "test_value"

      context = Awsm::WASI::Preview2::Context.build
        .inherit_env
        .build

      context.env["TEST_VAR"].should eq("test_value")
    end

    it "supports inherit_stdio" do
      context = Awsm::WASI::Preview2::Context.build
        .inherit_stdio
        .build

      # Should create handles without errors
      context.stdin_handle.should be_a(UInt32)
      context.stdout_handle.should be_a(UInt32)
      context.stderr_handle.should be_a(UInt32)
    end
  end

  describe "#get_input_stream" do
    it "returns the stdin stream" do
      context = Awsm::WASI::Preview2::Context.new

      stream = context.get_input_stream(context.stdin_handle)
      stream.should_not be_nil
      stream.should be_a(Awsm::WASI::Preview2::Interfaces::IO::InputStream)
    end

    it "returns nil for invalid handle" do
      context = Awsm::WASI::Preview2::Context.new

      stream = context.get_input_stream(999_u32)
      stream.should be_nil
    end
  end

  describe "#get_output_stream" do
    it "returns the stdout stream" do
      context = Awsm::WASI::Preview2::Context.new

      stream = context.get_output_stream(context.stdout_handle)
      stream.should_not be_nil
      stream.should be_a(Awsm::WASI::Preview2::Interfaces::IO::OutputStream)
    end

    it "returns the stderr stream" do
      context = Awsm::WASI::Preview2::Context.new

      stream = context.get_output_stream(context.stderr_handle)
      stream.should_not be_nil
      stream.should be_a(Awsm::WASI::Preview2::Interfaces::IO::OutputStream)
    end

    it "returns nil for invalid handle" do
      context = Awsm::WASI::Preview2::Context.new

      stream = context.get_output_stream(999_u32)
      stream.should be_nil
    end
  end
end
