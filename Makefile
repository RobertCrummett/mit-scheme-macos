# MIT/GNU Scheme 12.1 and scmutils for macOS on Apple silicon.
#
#   make           build build/mit-scheme and build/mechanics
#   make check     a quick test (under half a minute)
#   make test      all the tests
#   make bench     timings of some scmutils work
#   make install   copy the programs to $(PREFIX)/bin
#   make clean     delete build/, except the stage 0 download
#
# Scheme's compiler is written in Scheme, so the first build downloads
# MIT's own release for AArch64 once (stage 0, into build/stage0) to
# run it.  Everything else comes from src/.

PREFIX ?= /usr/local

# Apple silicon Macs start at macOS 11.
export MACOSX_DEPLOYMENT_TARGET = 11.0

B := build
LOGS := $(B)/logs

.PHONY: all check test bench install clean
all: $(B)/mit-scheme $(B)/mechanics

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
  uxtty uxutil terminfo tterm pruxdld pruxffi cmpint cmpintmd comutl
MICROCODE_SOURCES := $(MICROCODE:%=src/microcode/%.c)
MICROCODE_OBJECTS := $(MICROCODE:%=$(B)/obj/%.o) $(B)/obj/cmpauxmd.o $(B)/obj/usrdef.o

CC := xcrun clang
CPPFLAGS := -DHAVE_CONFIG_H -DMIT_SCHEME -DSIGNAL_HANDLERS_CAN_USE_SCHEME_STACK \
  -D_REENTRANT -DDEFAULT_LIBRARY_PATH='""' -Isrc/microcode
CFLAGS := -O3 -frounding-math -fno-builtin-floor -Wall -Wempty-body \
  -Wignored-qualifiers -Wimplicit-fallthrough -Wmissing-field-initializers \
  -Wnested-externs -Wpointer-arith -Wredundant-decls -Wshift-negative-value \
  -Wstrict-prototypes -Wtype-limits -Wundef -Wuninitialized -Wwrite-strings
LIBS := -framework CoreFoundation -lncurses -lm

$(B)/obj/%.o: src/microcode/%.c src/microcode/*.h | $(B)/obj
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

# The assembly that enters and leaves compiled code.
$(B)/obj/cmpauxmd.o: src/microcode/cmpauxmd.m4 | $(B)/obj
	{ echo 'define(__APPLE__,1)'; sed '/^#/D' $<; } | m4 > $(B)/obj/cmpauxmd.s
	$(CC) -c -o $@ $(B)/obj/cmpauxmd.s

# The table of primitives, found in the sources by findprim.
$(B)/obj/usrdef.c: $(MICROCODE_SOURCES) $(B)/obj/findprim
	cd src/microcode && $(abspath $(B)/obj/findprim) $(MICROCODE:%=%.c) \
	  cmpauxmd.m4 > $(abspath $@)
$(B)/obj/usrdef.o: $(B)/obj/usrdef.c
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<
$(B)/obj/findprim: src/microcode/findprim.c | $(B)/obj
	$(CC) $(CPPFLAGS) -O2 -o $@ $<

# The microcode alone, which runs Scheme during the build.
ENGINE := $(B)/obj/scheme
$(ENGINE): $(MICROCODE_OBJECTS)
	$(CC) -o $@ $^ $(LIBS)

$(B)/obj $(LOGS):
	mkdir -p $@

##### Running Scheme during the build

# $(call scheme,LOG,DIR,OPTIONS,EXPRESSION): evaluate EXPRESSION in DIR,
# with the microcode OPTIONS, output in build/logs/LOG.log.  The
# microcode stops reading options at the first it does not know
# (--batch-mode is the runtime's), and the runtime only warns about
# options it does not know, so that warning is an error here.
define scheme
@echo "  scheme  $(1)"
@cd $(2) && echo '$(4)' | nice $(abspath $(ENGINE)) $(3) --batch-mode \
  --no-init-file > $(abspath $(LOGS))/$(1).log 2>&1 \
  || { tail -20 $(abspath $(LOGS))/$(1).log; exit 1; }
@! grep -q "Unhandled command line options" $(LOGS)/$(1).log \
  || { echo "$(1): Scheme ignored options"; exit 1; }
endef

##### Stage 0: MIT's release, to run the compiler

STAGE0 := $(B)/stage0
STAGE0_TARBALL := mit-scheme-12.1-aarch64le.tar.gz
STAGE0_URL := https://ftp.gnu.org/gnu/mit-scheme/stable.pkg/12.1/$(STAGE0_TARBALL)
STAGE0_SHA256 := 708ffec51843adbc77873fc18dd3bafc4bd94c96a8ad5be3010ff591d84a2a8b

$(B)/downloads/$(STAGE0_TARBALL):
	mkdir -p $(@D)
	curl -fL --retry 2 -o $@.part $(STAGE0_URL)
	echo "$(STAGE0_SHA256)  $@.part" | shasum -a 256 -c --quiet
	mv $@.part $@

# Its band, all.com (runtime, sf and compiler), and the options its
# scripts load.
$(STAGE0)/lib/all.com: $(B)/downloads/$(STAGE0_TARBALL)
	rm -rf $(STAGE0) && mkdir -p $(STAGE0)
	tar -xzf $< -C $(STAGE0) --strip-components 2 \
	  $(foreach d,lib etc runtime sf compiler cref star-parser,mit-scheme-12.1/src/$(d))
	touch $@

STAGE0_SCHEME := --library $(abspath $(STAGE0)/lib) --band all.com
# Upstream's adapter of an older host to this tree's sources (a no-op
# for 12.1 on 12.1).
ADAPT := (load "$(abspath src/runtime/host-adapter.scm)")

##### The Scheme system, compiled from src/ in build/scheme

# The Scheme folders, copied to build/scheme, where MIT's scripts syntax
# (sf) and compile (cf) them in place.  build/scheme is also the
# library folder while the bands are made.
SCHEME_DIRS := runtime sf compiler cref sos libraries
SCHEME_SOURCES := $(shell find $(SCHEME_DIRS:%=src/%) src/optiondb.scm -type f)
S := $(B)/scheme

$(S)/.copied: $(SCHEME_SOURCES)
	mkdir -p $(S)
	rsync -a $(SCHEME_DIRS:%=src/%) src/optiondb.scm $(S)/
	touch $@

# Syntax runtime, sf, compiler and cref, with stage 0.
$(S)/.syntaxed: $(S)/.copied $(STAGE0)/lib/all.com $(ENGINE) | $(LOGS)
	$(call scheme,syntax-runtime,$(S)/runtime,$(STAGE0_SCHEME),(begin $(ADAPT) (load "runtime.sf")))
	$(call scheme,syntax-sf,$(S)/sf,$(STAGE0_SCHEME),(begin $(ADAPT) (load "sf.sf")))
	$(call scheme,syntax-compiler,$(S)/compiler,$(STAGE0_SCHEME),(begin $(ADAPT) (load "compiler.sf")))
	$(call scheme,syntax-cref,$(S)/cref,$(STAGE0_SCHEME),(begin $(ADAPT) (load "cref.sf")))
	touch $@

# Stage 1: this tree's compiler, compiled by stage 0's.  Stage 0's code
# has a bug of the AArch64 compiler this tree fixes (a loop counter kept
# in a register across a call that can lose it), so nothing of it is
# kept: stage 1 only compiles everything again.
STAGE1 := $(B)/stage1
$(STAGE1)/compiler.com: $(S)/.syntaxed
	mkdir -p $(STAGE1)
	rsync -a --exclude '*.com' --exclude '*.bci' $(S)/compiler $(S)/sf $(S)/cref $(S)/runtime $(STAGE1)/
	cp src/optiondb.scm $(STAGE1)/
	$(call scheme,stage1-compile,$(STAGE1)/compiler,$(STAGE0_SCHEME),(begin $(ADAPT) (load "compiler.cbf")))
	$(call scheme,stage1-band,$(STAGE1),--library $(abspath $(STAGE0)/lib) --band runtime.com,\
	  (begin (load-option (quote sf)) (with-working-directory-pathname "compiler" (lambda () (load "make" (quote (runtime))))) (disk-save "compiler.com")))

STAGE1_SCHEME := --library $(abspath $(STAGE0)/lib) --band $(abspath $(STAGE1)/compiler.com)

# Compile runtime, sf, compiler and cref with stage 1.
$(S)/.compiled: $(S)/.syntaxed $(STAGE1)/compiler.com
	$(call scheme,compile-runtime,$(S)/runtime,$(STAGE1_SCHEME),(load "runtime.cbf"))
	$(call scheme,compile-sf,$(S)/sf,$(STAGE1_SCHEME),(load "sf.cbf"))
	$(call scheme,compile-compiler,$(S)/compiler,$(STAGE1_SCHEME),(load "compiler.cbf"))
	$(call scheme,compile-cref,$(S)/cref,$(STAGE1_SCHEME),(load "cref.cbf"))
	touch $@

##### The bands: saved Scheme worlds

BANDS := $(B)/bands
NEW_SCHEME = --library $(abspath $(S)) --band $(abspath $(BANDS))/$(1)

# The runtime, loaded cold from its compiled files.
$(BANDS)/runtime.com: $(S)/.compiled $(ENGINE)
	mkdir -p $(BANDS)
	$(call scheme,runtime-band,$(S)/runtime,--library $(abspath $(S)) --fasl make.com,(disk-save "$(abspath $@)"))

# The runtime with sf and the compiler: upstream's all.com.
$(BANDS)/compiler.com: $(BANDS)/runtime.com
	$(call scheme,compiler-band,$(S),$(call NEW_SCHEME,runtime.com),\
	  (begin (load-option (quote compiler)) (load-option (quote sf)) (disk-save "$(abspath $@)")))

# sos and the R7RS libraries, compiled by the new system.
$(S)/.compiled-extras: $(BANDS)/compiler.com
	$(call scheme,compile-sos,$(S)/sos,$(call NEW_SCHEME,compiler.com),(load "compile"))
	$(call scheme,compile-libraries,$(S)/libraries,$(call NEW_SCHEME,compiler.com),(load "compile"))
	touch $@

# What mit-scheme starts with: the compiler, the line editor and the
# graphics device.
$(BANDS)/all.com: $(BANDS)/compiler.com $(S)/.compiled-extras src/bands/all.scm \
    $(wildcard src/repl/*.scm src/graphics/*.scm)
	rm -rf $(B)/extras && mkdir -p $(B)/extras
	cp src/repl/*.scm src/graphics/device.scm $(B)/extras/
	$(call scheme,all-band,$(B)/extras,$(call NEW_SCHEME,compiler.com),\
	  (begin (load "$(abspath src/bands/all.scm)") (disk-save "$(abspath $@)")))

# scmutils, compiled by the new system.
SCMUTILS_SOURCES := $(shell find src/scmutils -type f)
$(B)/scmutils/.compiled: $(SCMUTILS_SOURCES) $(BANDS)/all.com
	mkdir -p $(B)/scmutils
	rsync -a src/scmutils/ $(B)/scmutils/
	$(call scheme,scmutils-compile,$(B)/scmutils,$(call NEW_SCHEME,all.com),(load "compile"))
	touch $@

# What mechanics starts with: all.com with scmutils.
$(BANDS)/mechanics.com: $(B)/scmutils/.compiled src/bands/mechanics.scm
	$(call scheme,mechanics-band,$(B)/scmutils,$(call NEW_SCHEME,all.com),\
	  (begin (load "$(abspath src/bands/mechanics.scm)") (disk-save "$(abspath $@)")))

##### The programs

# The window program for plots.
$(B)/mit-scheme-graphics: src/graphics/window.m
	$(CC) -O2 -Wall -fobjc-arc -framework Cocoa -framework CoreText \
	  -framework ImageIO -framework UniformTypeIdentifiers -o $@ $<

$(B)/mit-scheme: $(ENGINE) $(BANDS)/all.com $(BANDS)/mechanics.com $(B)/mit-scheme-graphics
	cp $(ENGINE) $@

$(B)/mechanics: $(B)/mit-scheme
	ln -sf mit-scheme $@

clean:
	find $(B) -mindepth 1 -maxdepth 1 ! -name downloads -exec rm -rf {} +
