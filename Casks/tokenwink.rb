cask "tokenwink" do
  arch arm: "arm64", intel: "x86_64"

  version "0.7.1"
  sha256 arm:   "4aefdebdaab05f59e1a9532abc9d82f9d0d5d73f6a9a86cb24f9d91ac4427e17",
         intel: "5f7fa39955a34b94953a9ba338f91545142e9bd86858e9f04769d4d4da672b1c"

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
