require "../../spec_helper"

describe "Awsm::WASI::ResourceTable" do
  it "starts with no resources" do
    table = Awsm::WASI::ResourceTable(String).new
    table.size.should eq(0)
  end

  it "adds resources and returns handles" do
    table = Awsm::WASI::ResourceTable(String).new
    handle1 = table.add("first")
    handle2 = table.add("second")

    handle1.should eq(1_u32)
    handle2.should eq(2_u32)
    table.size.should eq(2)
  end

  it "retrieves resources by handle" do
    table = Awsm::WASI::ResourceTable(String).new
    handle = table.add("test")

    resource = table.get(handle)
    resource.should eq("test")
  end

  it "returns nil for invalid handles" do
    table = Awsm::WASI::ResourceTable(String).new
    resource = table.get(999_u32)
    resource.should be_nil
  end

  it "raises on get! with invalid handle" do
    table = Awsm::WASI::ResourceTable(String).new
    expect_raises(Exception, /Invalid resource handle/) do
      table.get!(999_u32)
    end
  end

  it "removes resources" do
    table = Awsm::WASI::ResourceTable(String).new
    handle = table.add("test")

    removed = table.remove(handle)
    removed.should eq("test")
    table.size.should eq(0)
    table.get(handle).should be_nil
  end

  it "checks if handles exist" do
    table = Awsm::WASI::ResourceTable(String).new
    handle = table.add("test")

    table.has?(handle).should be_true
    table.has?(999_u32).should be_false
  end

  it "clears all resources" do
    table = Awsm::WASI::ResourceTable(String).new
    table.add("first")
    table.add("second")

    table.size.should eq(2)
    table.clear
    table.size.should eq(0)
  end

  it "handles different resource types" do
    int_table = Awsm::WASI::ResourceTable(Int32).new
    handle = int_table.add(42)
    int_table.get(handle).should eq(42)

    array_table = Awsm::WASI::ResourceTable(Array(String)).new
    arr_handle = array_table.add(["a", "b", "c"])
    array_table.get(arr_handle).should eq(["a", "b", "c"])
  end
end
