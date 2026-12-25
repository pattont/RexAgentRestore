class RexAgentRestore < Formula
  desc "Resume coding agent chats (Codex, OpenCode, Gemini CLI, ...) after Rex restarts"
  homepage "https://github.com/pattont/RexAgentRestore"
  url "https://github.com/pattont/RexAgentRestore/archive/refs/tags/v0.2.8.tar.gz"
  sha256 "c30f353eb679ff33f9543b73c1d6867e546fe918b8412cd36ac765bcba5f1286"
  license "MIT"
  head "https://github.com/pattont/RexAgentRestore.git", branch: "main"

  depends_on "jq"

  def install
    bin.install "bin/rex-agent-restore"
    pkgshare.install Dir["share/rex-agent-restore/*"]
  end

  def caveats
    <<~EOS
      Finish the setup with one command:
        rex-agent-restore install

      It finds the coding agents you have (Claude Code, Codex, OpenCode, Gemini
      CLI, Cursor Agent, and more), adds a hook or plugin to each, a line to
      your shell's startup file, and palette actions to Rex. Files are backed
      up first. Where Rex resumes Claude Code itself (Program Resume), Claude
      Code is left to Rex.

      Using Codex? Run /hooks in Codex once and approve "Rex Agent Restore".
      Before your first Rex restart, save the chats already open:
        rex-agent-restore capture
      Undo everything with:
        rex-agent-restore uninstall
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/rex-agent-restore version")

    ENV["HOME"] = testpath
    (testpath/".claude").mkpath
    system bin/"rex-agent-restore", "install", "--agents", "claude", "--no-shell", "--no-rex"
    assert_match "hook claude", (testpath/".claude/settings.json").read

    # The hook records nothing (and prints nothing) outside Rex.
    output = pipe_output("#{bin}/rex-agent-restore hook claude",
                         '{"hook_event_name":"SessionStart","session_id":"x"}')
    assert_empty output
  end
end
