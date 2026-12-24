class Letitcook < Formula
  desc "Leave your Mac working, locked and dark while AI agents keep going"
  homepage "https://github.com/chandansgowda/letitcook"
  license "MIT"
  head "https://github.com/chandansgowda/letitcook.git", branch: "main"

  depends_on macos: :sonoma

  def install
    system "./build.sh", "release"
    prefix.install Dir[".build/**/LetItCook.app"].reject { |app| File.symlink?(app) }.first => "LetItCook.app"
    bin.install_symlink prefix/"LetItCook.app/Contents/MacOS/letitcook"
  end

  def caveats
    <<~EOS
      Before the first use, and again after every update, run:
        letitcook setup

      It asks for the Accessibility permission, which letitcook needs to block the
      keyboard and mouse while your Mac is locked.
    EOS
  end

  test do
    assert_match "letitcook --apple-lock", shell_output("#{bin}/letitcook --help")
  end
end
