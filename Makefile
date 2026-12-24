# MIT/GNU Scheme 12.1 and scmutils for macOS on Apple silicon.
#
#   make           build build/mit-scheme and build/mechanics
#   make check     a quick test (under half a minute)
#   make test      all the tests, with check-build
#   make check-build  that wrong ways to build stop with a clear line
#   make bench     timings of some scmutils work
#   make install   copy the programs to $(PREFIX)/bin
#   make uninstall remove them from there
#   make dist      a tarball of them, for others
#   make clean     delete build/, except the stage 0 download
#
# Scheme's compiler is written in Scheme, so the first build downloads
# MIT's own release for AArch64 once (stage 0, into build/stage0) to
# run it.  Everything else comes from src/.

PREFIX ?= /usr/local
# zsh, the Mac's shell, leaves the ~ of "make install PREFIX=~/x" to
# make.
override PREFIX := $(patsubst ~/%,$(HOME)/%,$(patsubst ~,$(HOME),$(PREFIX)))

# Apple silicon Macs start at macOS 11.
export MACOSX_DEPLOYMENT_TARGET = 11.0
# The build and the tests give Scheme its options, not the environment;
# and cd goes where it is told, whatever CDPATH says.
unexport MITSCHEME_BAND MITSCHEME_LIBRARY_PATH MITSCHEME_HEAP_SIZE \
  MITSCHEME_STACK_SIZE MITSCHEME_INF_DIRECTORY MITSCHEME_LOAD_OPTIONS \
  MITSCHEME_PLAIN_REPL MITSCHEME_REPL_TRACE CDPATH

B := build
LOGS := $(B)/logs
# Commands are shown in short, one line each; "make V=1" shows them in
# full.  A fresh build prints no warnings: keep it so.
Q := $(if $(V),,@)
# A step that fails deletes what it was making (a band cut short by a
# full disk, say), so that the next make makes it again.
.DELETE_ON_ERROR:

.PHONY: all check test check-build bench install uninstall dist clean
all: $(B)/mit-scheme $(B)/mechanics

##### What the build needs, checked first

# The paths are relative to this folder.
ifeq ($(wildcard src/microcode/boot.c),)
$(error run make in the folder of this Makefile, or make -C that folder)
endif

# Stage 0, and the code the compiler makes, are for Apple silicon.  (A
# shell under Rosetta is fine: the programs made are arm64.)
ifneq ($(shell sysctl -n hw.optional.arm64 2> /dev/null),1)
$(error this port needs a Mac with Apple silicon (M1 or later), not an Intel Mac)
endif

# As root, make only installs what make built (sudo make install), or
# uninstalls it: files
# of root's in build/ would stop the next make.  Otherwise build/ must be
# writable, and there is one make at a time in a folder, as two would
# make the same files at once: $(B)/.make-pid is the number of the one
# running.  A make run by a make is a part of it.
ROOT := $(filter 0,$(shell id -u))
ifeq ($(MAKELEVEL),0)
ifneq ($(ROOT),)
ifneq ($(filter-out install uninstall,$(or $(MAKECMDGOALS),all)),)
$(error do not build as root: run make as yourself, then sudo make install)
endif
else
ifneq ($(shell mkdir -p $(B) 2> /dev/null && test -w $(B) && echo ok),ok)
$(error cannot write in $(CURDIR)/$(B): put the repository in a folder of yours)
endif
OTHER_MAKE := $(shell pid=`cat $(B)/.make-pid 2> /dev/null`; \
  if ps -o ucomm= -p "$$pid" 2> /dev/null | grep -q 'make *$$'; \
  then echo $$pid; else echo $$PPID > $(B)/.make-pid; fi)
ifneq ($(OTHER_MAKE),)
$(error another make (process $(OTHER_MAKE)) is running in this folder: let it finish)
endif
endif
endif

##### The microcode: Scheme's virtual machine, in C

MICROCODE := artutl avltree bkpt bignum bigprm bitstr boot bytevector \
  chacha12 chacha20 chacha8 char daemon debug dfloat error extern fasdump \
  fasl fasload fixnum floenv flonum fma gcloop generic hooks hunk intern \
  interp intprm keccak list lookprm lookup md5 memmag missing obstack option \
  osscheme ostty outf prchacha prentropy prim primutl prkeccak prmd5 ptrvec \
  purify purutl regex rgxprim step storage string syntax sysprim term \
  transact utabmd utils vector wind prosenv prosfile prosfs prosio prosproc \
  prospty prosterm prostty pruxsock intext pruxenv pruxfs pruxio ux uxctty \
  uxentropy uxenv uxfile uxfs uxio uxproc uxsig uxsock uxterm uxtop uxtrap \
  uxtty uxutil terminfo tterm pruxdld pruxffi cmpint cmpintmd comutl embedded
MICROCODE_SOURCES := $(MICROCODE:%=src/microcode/%.c)
MICROCODE_OBJECTS := $(MICROCODE:%=$(B)/obj/%.o) $(B)/obj/cmpauxmd.o $(B)/obj/usrdef.o

# Apple's clang, or another clang given as make CC=... (GCC cannot read
# Apple's headers).  CC in the environment is not used.
CC := xcrun clang -arch arm64
ifeq ($(findstring clang version,$(shell $(CC) --version 2>&1)),)
ifeq ($(origin CC),command line)
$(error CC=$(CC) is not a clang that runs: leave out CC=, for Apple's clang)
else
$(info $(shell $(CC) --version 2>&1))
$(error Apple's clang does not run: install the command line tools with xcode-select --install)
endif
endif
CPPFLAGS := -DHAVE_CONFIG_H -DMIT_SCHEME -DSIGNAL_HANDLERS_CAN_USE_SCHEME_STACK \
  -D_REENTRANT -Isrc/microcode
# The release's flags, and link-time optimization (2-7% faster).
CFLAGS := -O3 -flto -frounding-math -fno-builtin-floor -Wall -Wempty-body \
  -Wignored-qualifiers -Wimplicit-fallthrough -Wmissing-field-initializers \
  -Wnested-externs -Wpointer-arith -Wredundant-decls -Wshift-negative-value \
  -Wstrict-prototypes -Wtype-limits -Wundef -Wuninitialized -Wwrite-strings
LDFLAGS := -O3 -flto
LIBS := -framework CoreFoundation -lncurses -lm

# The C code is compiled with one line of output, not one per file: each
# compile runs $(SAY_CC), which prints the line only if it can make the
# folder $(CC_SAID) (mkdir fails if it is there), so only the first does;
# make removes the folder when it starts.  Warnings still show, and
# "make V=1" shows every command.
CC_SAID := $(B)/obj/.cc-said
$(shell rm -rf $(CC_SAID))
SAY_CC = @mkdir $(CC_SAID) 2> /dev/null && echo "  cc      src/microcode, src/graphics" || true

$(B)/obj/%.o: src/microcode/%.c src/microcode/*.h Makefile | $(B)/obj
	$(SAY_CC)
	$(Q)$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

# The assembly that enters and leaves compiled code.
$(B)/obj/cmpauxmd.o: src/microcode/cmpauxmd.m4 | $(B)/obj
	$(SAY_CC)
	$(Q){ echo 'define(__APPLE__,1)'; sed '/^#/D' $<; } | m4 > $(B)/obj/cmpauxmd.s
	$(Q)$(CC) -c -o $@ $(B)/obj/cmpauxmd.s

# The table of primitives, found in the sources by findprim.
$(B)/obj/usrdef.c: $(MICROCODE_SOURCES) $(B)/obj/findprim
	$(SAY_CC)
	$(Q)cd src/microcode && "$(abspath $(B)/obj/findprim)" $(MICROCODE:%=%.c) \
	  cmpauxmd.m4 > "$(abspath $@)" 2> /dev/null
$(B)/obj/usrdef.o: $(B)/obj/usrdef.c src/microcode/*.h Makefile
	$(SAY_CC)
	$(Q)$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<
$(B)/obj/findprim: src/microcode/findprim.c src/microcode/config.h | $(B)/obj
	$(SAY_CC)
	$(Q)$(CC) $(CPPFLAGS) -O2 -o $@ $<

# The graphics windows' program, part of the same executable.
$(B)/obj/window.o: src/graphics/window.m | $(B)/obj
	$(SAY_CC)
	$(Q)$(CC) -O2 -Wall -fobjc-arc -c -o $@ $<
OBJECTS := $(MICROCODE_OBJECTS) $(B)/obj/window.o
FRAMEWORKS := -framework Cocoa -framework CoreText -framework ImageIO \
  -framework UniformTypeIdentifiers

# The program without its files, which runs Scheme during the build.
# The Scheme steps need it but are not redone when it changes: what
# they make does not depend on the C code ("make clean" if it should).
ENGINE := $(B)/obj/scheme
$(ENGINE): $(OBJECTS)
	@echo "  link    $@"
	$(Q)$(CC) $(LDFLAGS) -o $@ $^ $(LIBS) $(FRAMEWORKS)

$(B)/obj $(LOGS):
	$(Q)mkdir -p $@

##### Running Scheme during the build

# $(call scheme,LOG,DIR,OPTIONS,EXPRESSION): evaluate EXPRESSION in DIR,
# with the microcode OPTIONS, output in build/logs/LOG.log.  The paths
# made absolute are quoted, for a clone in a folder whose name has a
# space ("My Projects").
define scheme
@echo "  scheme  $(1)"
@cd $(2) && echo '$(4)' | nice "$(abspath $(ENGINE))" $(3) --batch-mode \
  --no-init-file > "$(abspath $(LOGS))/$(1).log" 2>&1 \
  || { tail -20 "$(abspath $(LOGS))/$(1).log"; exit 1; }
endef

##### Stage 0: MIT's release, to run the compiler

STAGE0 := $(B)/stage0
STAGE0_TARBALL := mit-scheme-12.1-aarch64le.tar.gz
STAGE0_URL := https://ftp.gnu.org/gnu/mit-scheme/stable.pkg/12.1/$(STAGE0_TARBALL)
STAGE0_SHA256 := 708ffec51843adbc77873fc18dd3bafc4bd94c96a8ad5be3010ff591d84a2a8b

# curl's error is shown once, not once a try.
$(B)/downloads/$(STAGE0_TARBALL):
	@echo "  fetch   $(STAGE0_URL)"
	$(Q)mkdir -p $(@D)
	$(Q)curl -fsSL --retry 2 --connect-timeout 30 -o $@.part "$(STAGE0_URL)" 2> $@.err \
	  || { tail -1 $@.err; rm -f $@.part $@.err; echo "cannot download stage 0:" \
	       "connect to the internet and make again, or put the file in $(@D)"; exit 1; } >&2
	$(Q)rm -f $@.err && mv $@.part $@

# Its band, all.com (runtime, sf and compiler), and the options its
# scripts load.  The tarball is checked here, as it may have been put in
# build/downloads by hand, or be a web page that stood in for it.
$(STAGE0)/lib/all.com: $(B)/downloads/$(STAGE0_TARBALL)
	@echo "  untar   $(STAGE0)"
	$(Q)echo "$(STAGE0_SHA256)  $<" | shasum -a 256 -c --status || { rm -f $<; \
	  echo "$< is not MIT's release 12.1 (its SHA-256 differs), so it is deleted: make again" >&2; \
	  exit 1; }
	$(Q)rm -rf $(STAGE0) && mkdir -p $(STAGE0)
	$(Q)tar -xzf $< -C $(STAGE0) --strip-components 2 \
	  $(foreach d,lib etc runtime sf compiler cref star-parser,mit-scheme-12.1/src/$(d))
	$(Q)touch $@

STAGE0_SCHEME := --library "$(abspath $(STAGE0)/lib)" --band all.com
# Upstream's adapter of an older host to this tree's sources (a no-op
# for 12.1 on 12.1).
ADAPT := (load "$(abspath src/runtime/host-adapter.scm)")

##### The Scheme system, compiled from src/ in build/scheme

# The Scheme folders are copied to build/scheme, where MIT's scripts
# syntax (sf) and compile (cf) them in place; it is also the library
# folder while the bands are made.  Those scripts redo a file only if it
# is newer than its output, which misses a change to a definition,
# macro or record that other files use, or to the compiler: so a change
# to any file of a group redoes the whole group from a fresh copy.  The
# groups are runtime, sf, compiler and cref, which make the compiler;
# sos and libraries; scmutils.  A group's folders are among its
# prerequisites too, for a file deleted.  (The compiler's links to
# make.bin and make.com point to files it makes.)
sources = $(shell find $(1) ! -name make.bin ! -name make.com)
BOOT_DIRS := runtime sf compiler cref
BOOT_SOURCES := $(call sources,$(BOOT_DIRS:%=src/%))
EXTRA_DIRS := sos libraries
EXTRA_SOURCES := $(call sources,$(EXTRA_DIRS:%=src/%))
S := $(B)/scheme

# Syntax runtime, sf, compiler and cref, with stage 0.
$(S)/.syntaxed: $(BOOT_SOURCES) $(STAGE0)/lib/all.com | $(ENGINE) $(LOGS)
	$(Q)rm -rf $(BOOT_DIRS:%=$(S)/%) && mkdir -p $(S)
	$(Q)rsync -a --delete $(BOOT_DIRS:%=src/%) $(S)/
	$(call scheme,syntax-runtime,$(S)/runtime,$(STAGE0_SCHEME),(begin $(ADAPT) (load "runtime.sf")))
	$(call scheme,syntax-sf,$(S)/sf,$(STAGE0_SCHEME),(begin $(ADAPT) (load "sf.sf")))
	$(call scheme,syntax-compiler,$(S)/compiler,$(STAGE0_SCHEME),(begin $(ADAPT) (load "compiler.sf")))
	$(call scheme,syntax-cref,$(S)/cref,$(STAGE0_SCHEME),(begin $(ADAPT) (load "cref.sf")))
	$(Q)touch $@

# Stage 1: this tree's compiler, compiled by stage 0's.  Stage 0's code
# has a bug of the AArch64 compiler this tree fixes (a loop counter kept
# in a register across a call that can lose it), so nothing of it is
# kept: stage 1 only compiles everything again.
STAGE1 := $(B)/stage1
$(STAGE1)/.compiled: $(S)/.syntaxed
	$(Q)rm -rf $(STAGE1) && mkdir -p $(STAGE1)
	$(Q)rsync -a $(BOOT_DIRS:%=$(S)/%) $(STAGE1)/
	$(Q)cp src/optiondb.scm $(STAGE1)/
	$(call scheme,stage1-compile,$(STAGE1)/compiler,$(STAGE0_SCHEME),(begin $(ADAPT) (load "compiler.cbf")))
	$(Q)touch $@

# Stage 0's runtime with stage 1's compiler, loaded where it is used:
# stage 0 cannot save a band in a folder whose name is not ASCII.
STAGE1_SCHEME := --library "$(abspath $(STAGE0)/lib)" --band runtime.com
STAGE1_LOAD := (load-option (quote sf)) (with-working-directory-pathname \
  "$(abspath $(STAGE1))/compiler" (lambda () (load "make" (quote (runtime)))))

# Compile runtime, sf, compiler and cref with stage 1, all of them.
$(S)/.compiled: $(S)/.syntaxed $(STAGE1)/.compiled
	$(Q)find $(BOOT_DIRS:%=$(S)/%) \( -name '*.com' -o -name '*.bci' \) -delete
	$(call scheme,compile-runtime,$(S)/runtime,$(STAGE1_SCHEME),(begin $(STAGE1_LOAD) (load "runtime.cbf")))
	$(call scheme,compile-sf,$(S)/sf,$(STAGE1_SCHEME),(begin $(STAGE1_LOAD) (load "sf.cbf")))
	$(call scheme,compile-compiler,$(S)/compiler,$(STAGE1_SCHEME),(begin $(STAGE1_LOAD) (load "compiler.cbf")))
	$(call scheme,compile-cref,$(S)/cref,$(STAGE1_SCHEME),(begin $(STAGE1_LOAD) (load "cref.cbf")))
	$(Q)touch $@

##### The bands: saved Scheme worlds

BANDS := $(B)/bands
NEW_SCHEME = --library "$(abspath $(S))" --band "$(abspath $(BANDS))/$(1)"

# The runtime, loaded cold from its compiled files.
$(BANDS)/runtime.com: $(S)/.compiled
	$(Q)mkdir -p $(BANDS)
	$(call scheme,runtime-band,$(S)/runtime,--library "$(abspath $(S))" --fasl make.com,(disk-save "$(abspath $@)"))

# The runtime with sf and the compiler: upstream's all.com.
$(BANDS)/compiler.com: $(BANDS)/runtime.com src/optiondb.scm
	$(Q)cp src/optiondb.scm $(S)/
	$(call scheme,compiler-band,$(S),$(call NEW_SCHEME,runtime.com),\
	  (begin (load-option (quote compiler)) (load-option (quote sf)) (disk-save "$(abspath $@)")))

# sos and the R7RS libraries, compiled by the new system.
$(S)/.compiled-extras: $(EXTRA_SOURCES) $(BANDS)/compiler.com
	$(Q)rm -rf $(EXTRA_DIRS:%=$(S)/%)
	$(Q)rsync -a --delete $(EXTRA_DIRS:%=src/%) $(S)/
	$(call scheme,compile-sos,$(S)/sos,$(call NEW_SCHEME,compiler.com),(load "compile"))
	$(call scheme,compile-libraries,$(S)/libraries,$(call NEW_SCHEME,compiler.com),(load "compile"))
	$(Q)touch $@

# What mit-scheme starts with: the compiler, the line editor and the
# graphics device.
$(BANDS)/all.com: $(BANDS)/compiler.com $(S)/.compiled-extras src/bands/all.scm \
    $(wildcard src/repl/*.scm src/graphics/*.scm)
	$(Q)rm -rf $(B)/extras && mkdir -p $(B)/extras
	$(Q)cp src/repl/*.scm src/graphics/device.scm $(B)/extras/
	$(call scheme,all-band,$(B)/extras,$(call NEW_SCHEME,compiler.com),\
	  (begin (load "$(abspath src/bands/all.scm)") (disk-save "$(abspath $@)")))

# scmutils, compiled by the new system.
SCMUTILS_SOURCES := $(call sources,src/scmutils)
$(B)/scmutils/.compiled: $(SCMUTILS_SOURCES) $(BANDS)/all.com
	$(Q)rm -rf $(B)/scmutils && mkdir -p $(B)/scmutils
	$(Q)rsync -a --delete src/scmutils/ $(B)/scmutils/
	$(call scheme,scmutils-compile,$(B)/scmutils,$(call NEW_SCHEME,all.com),(load "compile"))
	$(Q)touch $@

# What mechanics starts with: all.com with scmutils.
$(BANDS)/mechanics.com: $(B)/scmutils/.compiled src/bands/mechanics.scm
	$(call scheme,mechanics-band,$(B)/scmutils,$(call NEW_SCHEME,all.com),\
	  (begin (load "$(abspath src/bands/mechanics.scm)") (disk-save "$(abspath $@)")))

##### The program

# The files built into it (microcode/embedded.c): the bands first, then
# the debugging information of the system's compiled code, and the
# runtime's and scmutils' sources, for (source 'name) and the editors'
# servers (src/repl/ide.scm).
$(B)/files.tar: $(BANDS)/all.com $(BANDS)/mechanics.com
	@echo "  tar     $@"
	$(Q)rm -f $@
	$(Q)export COPYFILE_DISABLE=1; \
	tar -cf $@ --format ustar -C $(BANDS) all.com mechanics.com && \
	(cd $(S) && find runtime sf compiler cref sos -name '*.bci' | sort) \
	  | tar -rf $@ --format ustar -C $(S) -T - && \
	(cd src && { find runtime -maxdepth 1 -name '*.scm'; find scmutils -name '*.scm'; } \
	  | sort) | tar -rf $@ --format ustar -C src -T -

$(B)/mit-scheme: $(OBJECTS) $(B)/files.tar
	@echo "  link    $@"
	$(Q)$(CC) $(LDFLAGS) -o $@ $(OBJECTS) $(LIBS) $(FRAMEWORKS) \
	  -Wl,-sectcreate,__TEXT,__scheme_files,$(B)/files.tar

$(B)/mechanics: $(B)/mit-scheme
	$(Q)ln -sf mit-scheme $@

##### Tests

check: all
	@sh tests/run.sh

test: all
	@sh tests/run.sh all
	@MAKE="$(MAKE)" sh tests/build.sh

check-build: all
	@MAKE="$(MAKE)" sh tests/build.sh

bench: all
	@sh tests/bench.sh

# As root it builds nothing (see above), and installs what make built
# only if that is up to date.
install: $(if $(ROOT),,all)
	$(Q)$(MAKE) --no-print-directory -q all || { echo "$(B) is not up to date:" \
	  "run make first, then sudo make install" >&2; exit 1; }
	@echo "  install $(PREFIX)/bin/mit-scheme, mechanics"
	$(Q)mkdir -p "$(PREFIX)/bin" 2> /dev/null && test -w "$(PREFIX)/bin" || { echo \
	  "cannot write in $(PREFIX)/bin: sudo make install, or make install PREFIX=~/.local" >&2; \
	  exit 1; }
	$(Q)cp $(B)/mit-scheme "$(PREFIX)/bin/mit-scheme"
	$(Q)ln -sf mit-scheme "$(PREFIX)/bin/mechanics"

# What install put there, and only that: this port's mit-scheme (the
# program with the files built in, in __scheme_files) and the link
# mechanics to it.
uninstall:
	@echo "  remove  $(PREFIX)/bin/mit-scheme, mechanics"
	$(Q)cd "$(PREFIX)/bin" 2> /dev/null || exit 0; \
	test -w . || { echo "cannot write in $(PREFIX)/bin: sudo make uninstall" >&2; exit 1; }; \
	if [ "`readlink mechanics`" = mit-scheme ]; then rm -f mechanics; fi; \
	if otool -l mit-scheme 2> /dev/null | grep -q __scheme_files; then rm -f mit-scheme; \
	elif [ -e mit-scheme ]; then echo "left $(PREFIX)/bin/mit-scheme, which is not this port's"; fi

DIST := mit-scheme-12.1-macos-arm64
dist: all
	$(Q)rm -rf $(B)/$(DIST) && mkdir -p $(B)/$(DIST)
	$(Q)cp $(B)/mit-scheme README.md $(B)/$(DIST)/
	$(Q)cp COPYING $(B)/$(DIST)/COPYING
	$(Q)cp src/scmutils/COPYING $(B)/$(DIST)/COPYING-scmutils
	$(Q)ln -s mit-scheme $(B)/$(DIST)/mechanics
	$(Q)COPYFILE_DISABLE=1 tar -czf $(B)/$(DIST).tar.gz -C $(B) $(DIST)
	@echo "  made    $(B)/$(DIST).tar.gz"

clean:
	$(Q)find $(B) -mindepth 1 -maxdepth 1 ! -name downloads -exec rm -rf {} +
