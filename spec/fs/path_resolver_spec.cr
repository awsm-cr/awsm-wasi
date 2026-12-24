require "../spec_helper"

private alias FS = Awsm::WASI::FS
private alias Code = Awsm::WASI::ErrorCode

# A sandbox directory next to a secret that must stay unreachable.
private def with_sandbox(&)
  outer = File.realpath(Dir.tempdir) + "/" + Path[File.tempname("awsm-escape")].basename
  Dir.mkdir_p("#{outer}/box/sub/deep")
  File.write("#{outer}/secret", "secret")
  File.write("#{outer}/box/file", "ok")
  begin
    yield outer, FS::HostDirectory.open("#{outer}/box")
  ensure
    FileUtils.rm_rf(outer)
  end
end

private def lookup(base, path, follow = true) : {String?, Bool} | Code
  FS::PathResolver.resolve(base, path, follow) do |target|
    target.stat
    {target.name, target.must_be_directory}
  end
rescue ex : Awsm::WASI::SystemError
  ex.code
end

describe FS::PathResolver do
  it "resolves dots, repeated slashes and in-tree parents" do
    with_sandbox do |_, box|
      lookup(box, "file").should eq({"file", false})
      lookup(box, "sub/.//deep/../../sub/../file").should eq({"file", false})
      lookup(box, ".").should eq({nil, true})
      lookup(box, "sub/..").should eq({nil, true})
      lookup(box, "sub/").should eq({"sub", true})
      lookup(box, "file/").should eq Code::NotDirectory
      lookup(box, "file/x").should eq Code::NotDirectory
      lookup(box, "missing/x").should eq Code::NoEntry
      lookup(box, "").should eq Code::NoEntry
    end
  end

  it "refuses to leave the base directory" do
    with_sandbox do |outer, box|
      lookup(box, "#{outer}/secret").should eq Code::NotPermitted
      lookup(box, "/file").should eq Code::NotPermitted
      lookup(box, "..").should eq Code::NotPermitted
      lookup(box, "../secret").should eq Code::NotPermitted
      lookup(box, "../box/file").should eq Code::NotPermitted
      lookup(box, "sub/../../secret").should eq Code::NotPermitted
    end
  end

  it "contains symbolic links, dangling or not" do
    with_sandbox do |outer, box|
      File.symlink("#{outer}/secret", "#{outer}/box/absolute")
      File.symlink("../secret", "#{outer}/box/relative")
      File.symlink("..", "#{outer}/box/sub/up")
      File.symlink("../..", "#{outer}/box/sub/out")
      File.symlink("../nowhere", "#{outer}/box/dangling")
      File.symlink("sub/deep", "#{outer}/box/inside")
      lookup(box, "absolute").should eq Code::NotPermitted
      lookup(box, "relative").should eq Code::NotPermitted
      lookup(box, "dangling").should eq Code::NotPermitted
      lookup(box, "sub/out/secret").should eq Code::NotPermitted
      lookup(box, "sub/up/file").should eq({"file", false})
      lookup(box, "inside/../../file").should eq({"file", false})
      lookup(box, "relative", follow: false).should eq({"relative", false})
      lookup(box, "relative/", follow: false).should eq Code::NotPermitted
    end
  end

  it "bounds link expansion, path length and depth" do
    with_sandbox do |outer, box|
      File.symlink("loop", "#{outer}/box/loop")
      File.symlink("wide/wide", "#{outer}/box/wide")
      lookup(box, "loop").should eq Code::Loop
      lookup(box, "loop/x").should eq Code::Loop
      lookup(box, "wide/x").should eq Code::Loop
      lookup(box, "a" * 5000).should eq Code::NameTooLong
      lookup(box, "a\0b").should eq Code::Invalid
      lookup(box, String.new(Bytes[0xff, 0x61])).should eq Code::IllegalByteSequence
    end
  end

  it "stays inside when directories are swapped for links concurrently" do
    with_sandbox do |outer, box|
      Dir.mkdir("#{outer}/box/swap")
      File.write("#{outer}/box/swap/secret", "inside")
      done = Atomic(Bool).new(false)
      spawn do
        200.times do
          File.rename("#{outer}/box/swap", "#{outer}/box/parked")
          File.symlink("..", "#{outer}/box/swap")
          Fiber.yield
          File.delete("#{outer}/box/swap")
          File.rename("#{outer}/box/parked", "#{outer}/box/swap")
          Fiber.yield
        end
        done.set(true)
      end
      until done.get
        begin
          FS::PathResolver.resolve(box, "swap/secret", true) do |target|
            file = target.parent.open_file(target.name!, FS::OpenOptions.new)
            buffer = Bytes.new(16)
            String.new(buffer[0, file.pread(buffer, 0_u64)]).should eq "inside"
            file.close
          end
        rescue ex : Awsm::WASI::SystemError
        end
        Fiber.yield
      end
    end
  end
end
