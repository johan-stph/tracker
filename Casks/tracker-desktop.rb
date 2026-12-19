cask "tracker-desktop" do
  version "0.2.0"
  sha256 "645e048578bd6500f8983daaca8576bd42ac8e92a4e39098ef5fc6ecf9fd732e"

  url "https://github.com/johan-stph/tracker/releases/download/v#{version}/tracker-desktop-#{version}-aarch64-apple-darwin.zip"
  name "Tracker"
  desc "Manage local topics, inbox items and Codex sessions"
  homepage "https://github.com/johan-stph/tracker"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on formula: "johan-stph/tracker/tracker"

  app "Tracker.app"
end
