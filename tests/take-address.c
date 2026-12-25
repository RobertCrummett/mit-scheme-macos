/* For tests/run.sh: a library that takes, before Scheme starts, the
   address where Scheme asks for its memory (TAKE=memory), or the one
   where it maps the memory's code view (TAKE=view), so that the memory
   must go elsewhere (src/microcode/ux.c).  Loaded with
   DYLD_INSERT_LIBRARIES.  */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

__attribute__ ((constructor)) static void
take_address (void)
{
  const char * what = (getenv ("TAKE"));
  uint64_t address = (UINT64_C (1) << 43);
  if ((what != 0) && ((strcmp (what, "view")) == 0))
    address |= (UINT64_C (1) << 44);
  if ((mmap (((void *) address), 16384, PROT_READ,
	     (MAP_PRIVATE | MAP_ANON | MAP_FIXED), (-1), 0))
      == MAP_FAILED)
    abort ();
}
