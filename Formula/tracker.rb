class Tracker < Formula
  desc "Track local work topics, references and handovers across agent sessions"
  homepage "https://github.com/johan-stph/tracker"
  url "https://github.com/johan-stph/tracker/releases/download/v0.5.0/tracker-0.5.0-aarch64-apple-darwin.tar.gz"
  version "0.5.0"
  sha256 "aa117756bfbd90461f3149d53dc4315f135e63d218a9ee87c09584ffcf374558"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "tracker", "tracker-mcp"
  end

  test do
    ENV["TRACKER_HOME"] = testpath/"data"
    ENV["CODEX_HOME"] = testpath/"codex"
    system bin/"tracker", "track", "TEST-1"
    assert_match "TEST-1", shell_output("#{bin}/tracker list")
    system bin/"tracker", "skill", "install"
    assert_path_exists testpath/"codex/skills/tracker/SKILL.md"
    assert_path_exists bin/"tracker-mcp"
  end
end
