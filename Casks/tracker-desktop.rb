cask "tracker-desktop" do
  version "0.3.0"
  sha256 "8dd11d2d7bbab7796b233caef11b4faa2a96fafe134271e10fc07c30f428082f"

  url "https://github.com/johan-stph/tracker/releases/download/v#{version}/tracker-desktop-#{version}-aarch64-apple-darwin.zip"
  name "Tracker"
  desc "Manage local topics, inbox items and coding assistant sessions"
  homepage "https://github.com/johan-stph/tracker"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on formula: "johan-stph/tracker/tracker"

  app "Tracker.app"
end
