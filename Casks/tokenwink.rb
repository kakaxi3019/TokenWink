cask "tokenwink" do
  version "0.5.0"
  sha256 "02e616838104b85baa199638121cedd3192b97f86af7ee2c142ac8dd3f762ad0"

  url "https://github.com/kakaxi3019/TokenWink/releases/download/v#{version}/TokenWink.dmg"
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
