# SPDX-License-Identifier: Apache-2.0
# Build function for riscv64-linux-musl userspace targets (musl sysroot + the LLVM
# runtimes, including the Fortran runtime).

# Usage: build_musl_target <toolchain_prefix> <build_prefix> <install_prefix> <src_prefix>
#   toolchain_prefix: toolchain used to cross-compile (has bin/clang, bin/llvm-ar, ...)
#   build_prefix:     where to place build artifacts
#   install_prefix:   where to install the target (its clang-runtimes slot + resource dir)
#   src_prefix:       source tree root (has llvm-project)
build_musl_target() {
  local TOOLCHAIN=$1
  local BPREFIX=$2
  local IPREFIX=$3
  local SRC=$4

  local TRIPLE=riscv64-unknown-linux-musl
  local MARCH=rv64imafc
  local MABI=lp64f
  local SYSROOT=${IPREFIX}/lib/clang-runtimes/${TRIPLE}

  local CC="${TOOLCHAIN}/bin/clang${EXE} --target=${TRIPLE} -march=${MARCH} -mabi=${MABI}"
  CC="${CC} -mcmodel=medany --rtlib=compiler-rt --unwindlib=none -fuse-ld=lld"

  # musl libc into the per-target sysroot slot
  local MSRC=${BPREFIX}/musl-${MUSL_TAG}
  rm -rf ${MSRC}
  clone_if_not_exists ${MUSL_TAG} https://git.musl-libc.org/git/musl ${MSRC} ${MUSL_TAG_COMMIT_HASH}
  ## Configure and build
  mkdir -p ${BPREFIX}/musl
  cd ${BPREFIX}/musl
  ${MSRC}/configure --prefix=/usr --target=${TRIPLE} --disable-shared \
    CC="${CC}" AR="${TOOLCHAIN}/bin/llvm-ar${EXE}" RANLIB="${TOOLCHAIN}/bin/llvm-ranlib${EXE}"
  make -j${NPROC}
  rm -rf ${SYSROOT}
  make install DESTDIR=${SYSROOT}
  cd ${SRC}

  # Linux UAPI headers, which musl does not ship
  local LNX=linux-${LINUX_HEADERS_VERSION}
  local LTAR=${BPREFIX}/${LNX}.tar.xz
  local LHDR=${BPREFIX}/linux-headers
  [ -f ${LTAR} ] || curl -fL -o ${LTAR} \
    https://cdn.kernel.org/pub/linux/kernel/v${LINUX_HEADERS_VERSION%%.*}.x/${LNX}.tar.xz
  echo "${LINUX_HEADERS_SHA256}  ${LTAR}" | sha256sum -c - || exit 1
  rm -rf ${BPREFIX}/${LNX} ${LHDR}
  tar -xJf ${LTAR} -C ${BPREFIX}
  # The kernel build needs GNU Make 4, which macOS only has as Homebrew's gmake.
  local KMAKE=make
  if [ "$(uname)" = "Darwin" ]; then KMAKE=gmake; fi
  ${KMAKE} -C ${BPREFIX}/${LNX} ARCH=riscv INSTALL_HDR_PATH=${LHDR} headers_install
  cp -r ${LHDR}/include/* ${SYSROOT}/usr/include/
  # GPLv2 requires the licence texts to travel with the headers.
  mkdir -p ${SYSROOT}/usr/share/licenses/linux-headers
  cp -r ${BPREFIX}/${LNX}/COPYING ${BPREFIX}/${LNX}/LICENSES ${SYSROOT}/usr/share/licenses/linux-headers/

  #############################################################
  # LLVM runtimes (compiler-rt + libunwind + libc++abi + libc++)
  #############################################################
  local RTFLAGS="--target=${TRIPLE} -march=${MARCH} -mabi=${MABI} -mcmodel=medany"
  rm -rf ${BPREFIX}/musl-runtimes

  # Install libc++ and its headers straight into the sysroot, where --sysroot
  # already makes clang look; only compiler-rt is relocated afterward.
  cmake -S llvm-project/runtimes -B ${BPREFIX}/musl-runtimes \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${SYSROOT}/usr \
    -DCMAKE_SYSTEM_NAME=Linux \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DCMAKE_C_COMPILER=${TOOLCHAIN}/bin/clang${EXE} \
    -DCMAKE_CXX_COMPILER=${TOOLCHAIN}/bin/riscv64-clang++${EXE} \
    -DCMAKE_AR=${TOOLCHAIN}/bin/llvm-ar${EXE} \
    -DCMAKE_RANLIB=${TOOLCHAIN}/bin/llvm-ranlib${EXE} \
    -DCMAKE_SYSROOT=${SYSROOT} \
    -DCMAKE_C_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_CXX_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_ASM_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_C_FLAGS="${RTFLAGS}" \
    -DCMAKE_CXX_FLAGS="${RTFLAGS}" \
    -DCMAKE_ASM_FLAGS="${RTFLAGS}" \
    -DCMAKE_EXE_LINKER_FLAGS="--rtlib=compiler-rt --unwindlib=none -fuse-ld=lld" \
    -DLLVM_ENABLE_RUNTIMES="compiler-rt;libunwind;libcxxabi;libcxx" \
    -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF \
    -DLLVM_TARGETS_TO_BUILD=RISCV \
    -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
    -DCOMPILER_RT_OS_DIR="" \
    -DCOMPILER_RT_BUILD_BUILTINS=ON \
    -DCOMPILER_RT_BUILD_CRT=ON \
    -DCOMPILER_RT_BUILD_SANITIZERS=OFF \
    -DCOMPILER_RT_BUILD_XRAY=OFF \
    -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
    -DCOMPILER_RT_BUILD_PROFILE=OFF \
    -DCOMPILER_RT_BUILD_MEMPROF=OFF \
    -DCOMPILER_RT_BUILD_ORC=OFF \
    -DCOMPILER_RT_BUILD_GWP_ASAN=OFF \
    -DLIBCXX_HAS_MUSL_LIBC=ON \
    -DLIBCXX_CXX_ABI=libcxxabi \
    -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
    -DLIBCXX_ENABLE_SHARED=OFF \
    -DLIBCXXABI_ENABLE_SHARED=OFF \
    -DLIBUNWIND_ENABLE_SHARED=OFF \
    -DLIBCXX_ENABLE_STATIC=ON \
    -DLIBCXXABI_ENABLE_STATIC=ON \
    -DLIBUNWIND_ENABLE_STATIC=ON \
    -DLIBCXX_ENABLE_EXCEPTIONS=ON \
    -DLIBCXX_ENABLE_RTTI=ON \
    -DLIBCXXABI_ENABLE_EXCEPTIONS=ON \
    -DLIBCXX_INCLUDE_TESTS=OFF \
    -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
    -DLIBCXXABI_INCLUDE_TESTS=OFF \
    -DLIBUNWIND_INCLUDE_TESTS=OFF \
    -DLIBCXX_STATICALLY_LINK_ABI_IN_STATIC_LIBRARY=ON

  echo "[+] Building and installing the musl runtimes"
  cmake --build ${BPREFIX}/musl-runtimes -j${NPROC} --target install

  # libc++/libc++abi/libunwind and the C++ headers (including __config_site, which
  # per-target-dir OFF places in c++/v1 directly) are now in the sysroot, found via
  # --sysroot. compiler-rt is resolved from the clang resource dir instead, so move
  # its three files there under the generic names --rtlib=compiler-rt expects.
  local RESLIB="$(${TOOLCHAIN}/bin/clang${EXE} -print-resource-dir)/lib/${TRIPLE}"
  mkdir -p ${RESLIB}
  mv ${SYSROOT}/usr/lib/libclang_rt.builtins-riscv64.a ${RESLIB}/libclang_rt.builtins.a
  mv ${SYSROOT}/usr/lib/clang_rt.crtbegin-riscv64.o ${RESLIB}/clang_rt.crtbegin.o
  mv ${SYSROOT}/usr/lib/clang_rt.crtend-riscv64.o ${RESLIB}/clang_rt.crtend.o

  #####################################
  # Fortran runtime (flang-rt)
  #####################################
  # A separate configure, because flang-rt probes the libc++ headers that the
  # runtimes build above has just installed into the sysroot.
  local FRT_STAGE=${BPREFIX}/musl-flang-rt-install
  rm -rf ${BPREFIX}/musl-flang-rt ${FRT_STAGE}

  cmake -S llvm-project/runtimes -B ${BPREFIX}/musl-flang-rt \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${FRT_STAGE} \
    -DCMAKE_SYSTEM_NAME=Linux \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DCMAKE_C_COMPILER=${TOOLCHAIN}/bin/clang${EXE} \
    -DCMAKE_CXX_COMPILER=${TOOLCHAIN}/bin/riscv64-clang++${EXE} \
    -DCMAKE_Fortran_COMPILER=${TOOLCHAIN}/bin/flang${EXE} \
    -DCMAKE_AR=${TOOLCHAIN}/bin/llvm-ar${EXE} \
    -DCMAKE_RANLIB=${TOOLCHAIN}/bin/llvm-ranlib${EXE} \
    -DCMAKE_SYSROOT=${SYSROOT} \
    -DCMAKE_C_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_CXX_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_ASM_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_Fortran_COMPILER_TARGET=${TRIPLE} \
    -DCMAKE_C_FLAGS="${RTFLAGS}" \
    -DCMAKE_CXX_FLAGS="${RTFLAGS} -stdlib=libc++" \
    -DCMAKE_ASM_FLAGS="${RTFLAGS}" \
    -DCMAKE_Fortran_FLAGS="${RTFLAGS}" \
    -DCMAKE_EXE_LINKER_FLAGS="--rtlib=compiler-rt --unwindlib=none -fuse-ld=lld" \
    -DLLVM_ENABLE_RUNTIMES="flang-rt" \
    -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF \
    -DLLVM_TARGETS_TO_BUILD=RISCV \
    -DFLANG_RT_ENABLE_STATIC=ON \
    -DFLANG_RT_ENABLE_SHARED=OFF \
    -DFLANG_RT_INCLUDE_TESTS=OFF

  echo "[+] Building and installing the musl Fortran runtime"
  cmake --build ${BPREFIX}/musl-flang-rt -j${NPROC} --target install

  # The flang driver searches the compiler-rt directory for flang_rt.*, so place
  # the runtime beside the relocated compiler-rt files.
  local FRT_LIB=$(find ${FRT_STAGE} -name libflang_rt.runtime.a)
  [ -n "${FRT_LIB}" ] || { echo "libflang_rt.runtime.a not found under ${FRT_STAGE}"; return 1; }
  cp ${FRT_LIB} ${RESLIB}/libflang_rt.runtime.a
}
