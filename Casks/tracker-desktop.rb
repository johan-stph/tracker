cask "tracker-desktop" do
  version "0.5.0"
  sha256 "6ab988358d2e5532d342e80d080d7c698e30ff87d19e2a413953bd8ef1931d21"

  url "https://github.com/johan-stph/tracker/releases/download/v#{version}/tracker-desktop-#{version}-aarch64-apple-darwin.zip"
  name "Tracker"
  desc "Manage local topics, inbox items and coding assistant sessions"
  homepage "https://github.com/johan-stph/tracker"

  depends_on arch: :arm64
  depends_on macos: :sequoia
  depends_on formula: "johan-stph/tracker/tracker"

  app "Tracker.app"
end
