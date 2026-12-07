# typed: strict
# frozen_string_literal: true

# Generated from release/templates/skills_lint.rb.tmpl. To change it, edit the
# template and run `dart run bin/release.dart homebrew-formula` in release/.
class SkillsLint < Formula
  desc "Linter for AI agent skills (SKILL.md files)"
  homepage "https://github.com/google/skills_lint.dart"
  version "0.5.4"
  license "BSD-3-Clause"

  livecheck do
    url :stable
    regex(/^skills_lint-v?(\d+(?:\.\d+)+(?:\+\d+)?)$/i)
    strategy :github_latest
  end

  on_macos do
    depends_on macos: :sonoma

    on_arm do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-macos-arm64.tar.gz"
      sha256 "04848a847fda60e0df3308f5236fe8425452c8f661ec5f3f91d2d345087be6f2"
    end
    on_intel do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-macos-x64.tar.gz"
      sha256 "e8cab4c1247bf8154e13883ae454b9e7de29b69dfc6df12795ee0f1383543f84"
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-linux-x64.tar.gz"
      sha256 "24ef92cb840cbcbdf483aefcc62b9c1ebb5ddca1312895475379000a53d983e4"
    end
    on_arm do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-linux-arm64.tar.gz"
      sha256 "a8fab91d18cd8c9a2c8ca53ff4293a597ea3dbb882bc2aaa8c76fbb078cae708"
    end
  end

  def install
    # The archive holds LICENSE and one executable for this platform.
    bin.install Dir["skills_lint-*"].first => "skills_lint"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/skills_lint --version").strip

    (testpath/"skills/my-skill/SKILL.md").write <<~MARKDOWN
      ---
      name: my-skill
      description: A minimal skill that the Homebrew formula test lints.
      ---

      # My skill

      Body.
    MARKDOWN
    assert_match "Skill is valid", shell_output("#{bin}/skills_lint -d #{testpath}/skills")
  end
end
