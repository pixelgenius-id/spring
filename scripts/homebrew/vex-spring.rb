class Spring < Formula
  desc "Vexanium blockchain node and CLI tools (Spring Savanna consensus)"
  homepage "https://github.com/pixelgenius-id/spring"
  version "1.2.2-beta.1"
  license "MIT"

  on_macos do
    on_arm do
      url "https://github.com/pixelgenius-id/spring/releases/download/v#{version}/vex-spring-#{version}-macos-arm64.tar.gz"
      # Populate with shasum -a 256 vex-spring-<version>-macos-arm64.tar.gz in pixelgenius-id/homebrew-spring
      sha256 "REPLACE_WITH_ARM64_TARBALL_SHA256"
    end

    on_intel do
      url "https://github.com/pixelgenius-id/spring.git", tag: "v#{version}"
      depends_on "cmake" => :build
      depends_on "ninja" => :build
    end
  end

  head do
    url "https://github.com/pixelgenius-id/spring.git", branch: "vexanium"
    depends_on "cmake" => :build
    depends_on "ninja" => :build
  end

  depends_on "gmp"

  conflicts_with "vex", because: "both install nodeos, cleos, and keosd binaries"
  conflicts_with "eosio", because: "both install nodeos, cleos, and keosd binaries"

  def install
    if build.head? || Hardware::CPU.intel?
      system "git", "submodule", "update", "--init", "--recursive", "--depth", "1"
      mem_gb = (`sysctl -n hw.memsize`.to_i / (1024 * 1024 * 1024))
      jobs = [[mem_gb / 3, 1].max, Hardware::CPU.cores].min
      system "cmake", "-S", ".", "-B", "build", "-GNinja",
                      "-DCMAKE_BUILD_TYPE=Release",
                      *std_cmake_args
      system "cmake", "--build", "build", "--parallel", jobs.to_s,
                      "--target", "nodeos", "cleos", "keosd", "spring-util", "trace_api_util"
      bin.install "build/bin/nodeos",
                  "build/bin/cleos",
                  "build/bin/keosd",
                  "build/bin/spring-util",
                  "build/plugins/trace_api_plugin/utils/trace_api_util"
      bash_completion.install "libraries/cli11/bash-completion/completions/cleos",
                              "libraries/cli11/bash-completion/completions/spring-util"
    else
      bin_dir = Dir["**/bin/nodeos"].first&.sub(%r{/nodeos$}, "") || "usr/local/bin"
      bin.install "#{bin_dir}/nodeos",
                  "#{bin_dir}/cleos",
                  "#{bin_dir}/keosd",
                  "#{bin_dir}/spring-util"
      bin.install "#{bin_dir}/trace_api_util" if File.exist?("#{bin_dir}/trace_api_util")

      comp_dir = Dir["**/bash-completion/completions"].first
      if comp_dir
        bash_completion.install "#{comp_dir}/cleos" if File.exist?("#{comp_dir}/cleos")
        bash_completion.install "#{comp_dir}/spring-util" if File.exist?("#{comp_dir}/spring-util")
      end
    end
  end

  test do
    assert_match "v#{version}", shell_output("#{bin}/cleos version client")
  end
end
