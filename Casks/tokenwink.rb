cask "tokenwink" do
  arch arm: "arm64", intel: "x86_64"

  version "0.6.0"
  sha256 arm:   "5cfd21b421f9f946de0ed03303e09ea4f8d00f79924e6ef831a7fd3e2a8b9205",
         intel: "e66a8a90fcaaf7d32df6a3f07c20cb080867030dc30d2acde56f39ce11ca058d"

  url "https://github.com/kakaxi3019/TokenWink/releases/download/v#{version}/TokenWink-#{arch}.dmg"
  name "TokenWink"
  desc "Floating token monitor for Codex Desktop"
  homepage "https://github.com/kakaxi3019/TokenWink"

  depends_on macos: ">= :ventura"

  app "TokenWink.app"

  caveats <<~EOS
    This build is ad hoc signed and has not been notarized by Apple.
    Turn off Start with Codex in TokenWink before uninstalling.
  EOS
end
