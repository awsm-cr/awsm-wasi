require "spec"
require "file_utils"
require "./component_guest"

private REFUSED = ComponentGuest.failure("not-permitted")

# Two sandboxes and a secret side by side in one host directory.
private def with_guest(version : Int32, & : String, ComponentGuest, Awsm::Component::Value, Awsm::Component::Value ->) : Nil
  outer = File.realpath(Dir.tempdir) + "/" + Path[File.tempname("awsm-component")].basename
  Dir.mkdir_p("#{outer}/box/sub")
  Dir.mkdir_p("#{outer}/other")
  File.write("#{outer}/secret", "secret")
  File.write("#{outer}/box/file", "data")
  File.write("#{outer}/other/locked", "x")
  config = Awsm::WASI::Config.new
  config.preopen("/", host: "#{outer}/box")
  config.preopen("/ro", host: "#{outer}/other", read_only: true)
  begin
    ComponentGuest.run(version, config) { |guest| yield outer, guest, *Tuple(Awsm::Component::Value, Awsm::Component::Value).from(guest.directories) }
  ensure
    FileUtils.rm_rf(outer)
  end
end

{2, 3}.each do |version|
  describe "containment of WASI 0.#{version} components" do
    it "grants nothing by default" do
      ComponentGuest.run(version) do |guest|
        guest.directories.should be_empty
        guest.call("environment#get-arguments").should eq Awsm::Component::V.list([] of String)
        guest.call("environment#get-environment").should eq Awsm::Component::V.list([] of String)
      end
    end

    it "refuses every path out of the preopen, in every call" do
      with_guest(version) do |outer, guest, box, _|
        File.symlink("#{outer}/secret", "#{outer}/box/absolute")
        File.symlink("../secret", "#{outer}/box/relative")
        File.symlink("../planted", "#{outer}/box/dangling")
        File.symlink("..", "#{outer}/box/up")
        follow = Awsm::Component::V.flags(["symlink-follow"])
        escapes = ["#{outer}/secret", "/secret", "../secret", "sub/../../secret", "up/secret", "up/box/file"]
        (escapes + ["absolute", "relative"]).each do |path|
          guest.open(box, path).should eq REFUSED
          guest.file("link-at", box, follow, path, box.as(Awsm::Component::Resource).borrow, "stolen").should eq REFUSED
        end
        escapes.each do |path|
          guest.open(box, path, "create", access: {"write"}).should eq REFUSED
          guest.file("create-directory-at", box, path).should eq REFUSED
          guest.file("remove-directory-at", box, path).should eq REFUSED
          guest.file("unlink-file-at", box, path).should eq REFUSED
          guest.file("readlink-at", box, path).should eq REFUSED
          guest.file("symlink-at", box, "x", path).should eq REFUSED
          guest.file("rename-at", box, path, box.as(Awsm::Component::Resource).borrow, "stolen").should eq REFUSED
          guest.file("rename-at", box, "file", box.as(Awsm::Component::Resource).borrow, path).should eq REFUSED
        end
        guest.open(box, "dangling", "create", access: {"write"}).should eq REFUSED
        guest.file("symlink-at", box, "#{outer}/secret", "mine").should eq REFUSED
        guest.file("symlink-at", box, "../secret", "mine").should be_nil
        guest.open(box, "mine").should eq REFUSED
        Dir.children(outer).sort.should eq ["box", "other", "secret"]
        Dir.children("#{outer}/box").should_not contain("stolen")
        File.read("#{outer}/secret").should eq "secret"
        File.read("#{outer}/box/file").should eq "data"
      end
    end

    it "keeps read-only directories read-only, also for what is opened in them" do
      with_guest(version) do |outer, guest, box, locked|
        box_handle, handle = box.as(Awsm::Component::Resource).borrow, locked.as(Awsm::Component::Resource).borrow
        guest.open(locked, "locked").should be_a(Awsm::Component::Resource)
        inner = guest.open(locked, ".").as(Awsm::Component::Resource)
        {locked, inner}.each do |directory|
          guest.open(directory, "locked", access: {"write"}).should eq REFUSED
          guest.open(directory, "locked", "truncate").should eq REFUSED
          guest.open(directory, "new", "create").should eq REFUSED
          guest.open(directory, ".", access: {"read", "mutate-directory"}).should eq REFUSED
          guest.file("unlink-file-at", directory, "locked").should eq REFUSED
          guest.file("create-directory-at", directory, "d").should eq REFUSED
          guest.file("symlink-at", directory, "x", "y").should eq REFUSED
        end
        guest.file("rename-at", locked, "locked", box_handle, "stolen").should eq REFUSED
        guest.file("rename-at", box, "file", handle, "file").should eq REFUSED
        guest.file("link-at", locked, Awsm::Component::V.flags([] of String), "locked", box_handle, "stolen").should eq REFUSED
        Dir.children("#{outer}/other").should eq ["locked"]
        File.read("#{outer}/other/locked").should eq "x"
      end
    end

    it "bounds how many resources the guest holds" do
      config = Awsm::WASI::Config.new
      config.max_descriptors = 3
      config.preopen("/", vfs: VFS.memory)
      ComponentGuest.run(version, config) do |guest|
        root = guest.directories.first
        opened = Array.new(2) { guest.open(root, ".") }
        opened.each(&.should(be_a(Awsm::Component::Resource)))
        guest.open(root, ".").should eq ComponentGuest.failure("insufficient-memory")
        guest.store.drop(opened.first.as(Awsm::Component::Resource))
        guest.open(root, ".").should be_a(Awsm::Component::Resource)
      end
    end

    it "ends the guest when it exits" do
      ComponentGuest.run(version) do |guest|
        failure = expect_raises(Awsm::WASI::Exit) { guest.call("exit#exit", Awsm::Component::V.error) }
        failure.code.should eq 1
      end
    end

    it "tells the working directory only if there is one" do
      config = Awsm::WASI::Config.new
      name = version == 2 ? "environment#initial-cwd" : "environment#get-initial-cwd"
      ComponentGuest.run(version, config) { |guest| guest.call(name).should eq Awsm::Component::V.none }
      config.cwd = "/work"
      ComponentGuest.run(version, config) { |guest| guest.call(name).should eq Awsm::Component::V.option("/work") }
      config.cwd = "a\0b"
      expect_raises(ArgumentError, "initial directory contains NUL") { ComponentGuest.new(version, config) }
    end
  end
end
