require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::CLI::Stdin do
  describe ".get_stdin" do
    it "returns the stdin handle from context" do
      context = Awsm::WASI::Preview2::Context.new

      handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdin.get_stdin(context)

      handle.should eq(context.stdin_handle)
    end
  end
end

describe Awsm::WASI::Preview2::Interfaces::CLI::Stdout do
  describe ".get_stdout" do
    it "returns the stdout handle from context" do
      context = Awsm::WASI::Preview2::Context.new

      handle = Awsm::WASI::Preview2::Interfaces::CLI::Stdout.get_stdout(context)

      handle.should eq(context.stdout_handle)
    end
  end
end

describe Awsm::WASI::Preview2::Interfaces::CLI::Stderr do
  describe ".get_stderr" do
    it "returns the stderr handle from context" do
      context = Awsm::WASI::Preview2::Context.new

      handle = Awsm::WASI::Preview2::Interfaces::CLI::Stderr.get_stderr(context)

      handle.should eq(context.stderr_handle)
    end
  end
end
