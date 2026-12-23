require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::CLI::Exit do
  describe ".exit" do
    it "raises ExitException with code 0 for success" do
      begin
        Awsm::WASI::Preview2::Interfaces::CLI::Exit.exit(
          Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Success
        )
        fail "Expected ExitException to be raised"
      rescue ex : Awsm::WASI::Preview1::CLI::ExitException
        ex.code.should eq(0)
      end
    end

    it "raises ExitException with code 1 for failure" do
      begin
        Awsm::WASI::Preview2::Interfaces::CLI::Exit.exit(
          Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Failure
        )
        fail "Expected ExitException to be raised"
      rescue ex : Awsm::WASI::Preview1::CLI::ExitException
        ex.code.should eq(1)
      end
    end
  end

  describe "ExitStatus" do
    it "has success? predicate" do
      Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Success.success?.should be_true
      Awsm::WASI::Preview2::Interfaces::CLI::Exit::ExitStatus::Failure.success?.should be_false
    end
  end
end
