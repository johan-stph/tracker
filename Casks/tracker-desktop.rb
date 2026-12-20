cask "tracker-desktop" do
  version "0.4.0"
  sha256 "4b0dd8ff3803b6b771db1ac3fd9c601df171fd6d63a2f1718b568933be01e563"

  url "https://github.com/johan-stph/tracker/releases/download/v#{version}/tracker-desktop-#{version}-aarch64-apple-darwin.zip"
  name "Tracker"
  desc "Manage local topics, inbox items and coding assistant sessions"
  homepage "https://github.com/johan-stph/tracker"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on formula: "johan-stph/tracker/tracker"

  app "Tracker.app"
end
