require "./spec_helper"
require "awsm-wat"

# A module that writes "hi" to standard output and exits with code 3.
private PROGRAM = (
  "0061736d0100000001100360047f7f7f7f017f60017f0060000002460216776173695f736e617073686f745f707265766965" \
  "77310866645f7772697465000016776173695f736e617073686f745f70726576696577310970726f635f6578697400010302" \
  "01020503010001071302066d656d6f72790200065f737461727400020a13011100410141004101411010001a410310010b0b" \
  "11010041000b0b080000000300000068690a"
).hexbytes

# Exits with what a second thread left in memory.
private THREADS = <<-WAT
  (module
    (import "env" "memory" (memory 1 1 shared))
    (import "wasi" "thread-spawn" (func $spawn (param i32) (result i32)))
    (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
    (export "memory" (memory 0))
    (func (export "wasi_thread_start") (param i32) (param $argument i32)
      (i32.atomic.store (i32.const 0) (local.get $argument))
      (drop (memory.atomic.notify (i32.const 0) (i32.const 1))))
    (func (export "_start")
      (drop (call $spawn (i32.const 9)))
      (drop (memory.atomic.wait32 (i32.const 0) (i32.const 0) (i64.const -1)))
      (call $exit (i32.atomic.load (i32.const 0)))))
  WAT

# A component whose `run` returns successfully.
private COMPONENT = <<-WAT
  (component
    (core module $program (func (export "run") (result i32) i32.const 0))
    (core instance $program (instantiate $program))
    (func $run (result (result)) (canon lift (core func $program "run")))
    (instance $command (export "run" (func $run)))
    (export "wasi:cli/run@0.2.0" (instance $command)))
  WAT

# Compiles and runs the Crystal snippets of README.md, as a reader would.
private def run_snippets(directory : String) : Array({String, String})
  root = File.expand_path("..", __DIR__)
  path = {File.join(root, "lib"), File.join(root, "src"), ENV["CRYSTAL_PATH"]? || `crystal env CRYSTAL_PATH`.strip}.join(':')
  File.read(File.join(root, "README.md")).scan(/^```crystal\n(.*?)^```/m).map_with_index do |snippet, index|
    source = File.join(directory, "#{File.basename(directory)}-#{index}.cr")
    File.write(source, snippet[1])
    output, error = IO::Memory.new, IO::Memory.new
    status = Process.run("crystal", ["run", "--no-color", source], chdir: directory, env: {"CRYSTAL_PATH" => path}, output: output, error: error)
    {output.to_s, status.success? ? "" : error.to_s}
  end
end

describe "README.md" do
  it "contains only snippets that work" do
    directory = File.tempname("awsm-readme")
    Dir.mkdir_p(directory)
    begin
      File.write(File.join(directory, "program.wasm"), PROGRAM)
      component = Awsm::Component::Text::Parser.parse(COMPONENT)
      File.write(File.join(directory, "component.wasm"), Awsm::Component::Binary::Encoder.encode(component))
      File.write(File.join(directory, "threads.wasm"), Awsm::Binary::Encoder.encode(Awsm::Text::Parser.parse(THREADS)))
      run_snippets(directory).should eq [{"hi\nexit code: 3\n", ""}, {"succeeded\n", ""}, {"exit code: 9\n", ""}]
    ensure
      FileUtils.rm_rf(directory)
    end
  end
end
