require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::CLI::Environment do
  describe ".get_environment" do
    it "returns environment variables from context" do
      env = {"FOO" => "bar", "BAZ" => "qux"}
      context = Awsm::WASI::Preview2::Context.new(env: env)

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_environment(context)

      result.should eq(env.to_a)
    end

    it "returns empty array when no environment variables" do
      context = Awsm::WASI::Preview2::Context.new

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_environment(context)

      result.should be_empty
    end
  end

  describe ".get_arguments" do
    it "returns command-line arguments from context" do
      args = ["arg1", "arg2", "arg3"]
      context = Awsm::WASI::Preview2::Context.new(args: args)

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_arguments(context)

      result.should eq(args)
    end

    it "returns empty array when no arguments" do
      context = Awsm::WASI::Preview2::Context.new

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.get_arguments(context)

      result.should be_empty
    end
  end

  describe ".initial_cwd" do
    it "returns initial working directory from context" do
      context = Awsm::WASI::Preview2::Context.new(initial_cwd: "/some/path")

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.initial_cwd(context)

      result.should eq("/some/path")
    end

    it "returns nil when no initial_cwd set" do
      context = Awsm::WASI::Preview2::Context.new

      result = Awsm::WASI::Preview2::Interfaces::CLI::Environment.initial_cwd(context)

      result.should be_nil
    end
  end
end
