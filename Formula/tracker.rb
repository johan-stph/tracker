class Tracker < Formula
  desc "Track local work topics, references and handovers across agent sessions"
  homepage "https://github.com/johan-stph/tracker"
  head "https://github.com/johan-stph/tracker.git", branch: "main"

  depends_on "rust" => :build
  depends_on "sqlite"

  def install
    ENV.append "RUSTFLAGS", "-L native=#{Formula["sqlite"].opt_lib}"
    system "cargo", "build", "--release", "--workspace", "--locked"
    bin.install "target/release/tracker", "target/release/tracker-mcp"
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
