/* The files built into the program.

   The build links a tar archive into the executable, as the section
   __TEXT,__scheme_files: the bands (all.com, mechanics.com), the
   compressed debugging information of the compiled code (runtime/list.bci
   and so on), and scmutils' sources.  So the program needs no other
   files.

   A file in it is named as if the program were a folder: the band
   all.com of /usr/local/bin/mit-scheme is "/usr/local/bin/mit-scheme/
   all.com".  No real file has such a name, so open_fasl_input_file
   (fasl.c) can try the real file first.  */

#include "scheme.h"
#include "prims.h"
#include "osfs.h"
#include "option.h"
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <limits.h>
#include <stdlib.h>
#include <unistd.h>

static const uint8_t * archive;
static size_t archive_size;
static char * program_pathname;	/* the executable, links resolved */

static char *
copy_string (const char * s, size_t n)
{
  char * result = (OS_malloc (n + 1));
  memcpy (result, s, n);
  (result[n]) = '\0';
  return (result);
}

static void
find_archive (void)
{
  static bool found = false;
  if (!found)
    {
      unsigned long size = 0;
      archive = (getsectiondata ((&_mh_execute_header),
				 "__TEXT", "__scheme_files", (&size)));
      archive_size = ((archive == 0) ? 0 : size);
      found = true;
    }
}

/* The tar archive's entries are a 512-byte header (the name, the
   prefix of a long name, and the size in octal) and the data, padded
   to 512 bytes.  */

static size_t
octal (const uint8_t * p, unsigned int n)
{
  size_t value = 0;
  while ((n > 0) && ((*p) == ' '))
    (p += 1, n -= 1);
  while ((n > 0) && ((*p) >= '0') && ((*p) <= '7'))
    {
      value = ((value * 8) + ((*p) - '0'));
      (p += 1, n -= 1);
    }
  return (value);
}

static bool
entry_named_p (const uint8_t * header, const char * name)
{
  const char * h_name = ((const char *) header);
  const char * h_prefix = ((const char *) (header + 345));
  if ((h_prefix[0]) != '\0')
    {
      size_t n = (strnlen (h_prefix, 155));
      if (! ((strncmp (h_prefix, name, n) == 0) && ((name[n]) == '/')))
	return (false);
      name += (n + 1);
    }
  return ((strncmp (h_name, name, 100) == 0) && ((strlen (name)) <= 100));
}

/* The data of the file NAME, and its size in *SIZE, or 0.  The bands are
   first in the archive, so finding them is quick.  */
const void *
embedded_file (const char * name, size_t * size)
{
  const uint8_t * scan;
  const uint8_t * end;
  find_archive ();
  scan = archive;
  end = (archive + archive_size);
  while (((scan + 512) <= end) && ((scan[0]) != '\0'))
    {
      size_t n = (octal ((scan + 124), 12));
      char type = (scan[156]);
      if (((type == '0') || (type == '\0')) && (entry_named_p (scan, name)))
	{
	  if (size != 0)
	    (*size) = n;
	  return (scan + 512);
	}
      scan += (512 + (((n + 511) / 512) * 512));
    }
  return (0);
}

const char *
executable_pathname (void)
{
  if (program_pathname == 0)
    {
      char buffer [PATH_MAX];
      uint32_t size = (sizeof (buffer));
      char resolved [PATH_MAX];
      if ((_NSGetExecutablePath (buffer, (&size))) == 0
	  && (realpath (buffer, resolved)) != 0)
	program_pathname = (copy_string (resolved, (strlen (resolved))));
      else
	program_pathname = (copy_string (scheme_program_name, (strlen (scheme_program_name))));
    }
  return (program_pathname);
}

/* The folder the executable is in: the library folder unless --library
   or MITSCHEME_LIBRARY_PATH says otherwise.  */
const char *
executable_directory (void)
{
  const char * program = (executable_pathname ());
  const char * slash = (strrchr (program, '/'));
  return ((slash == 0)
	  ? "."
	  : (slash == program)
	  ? "/"
	  : (copy_string (program, (slash - program))));
}

/* If FILENAME names a file in the program, its name in the archive.  */
const char *
embedded_file_name (const char * filename)
{
  const char * program = (executable_pathname ());
  size_t n = (strlen (program));
  find_archive ();
  if ((archive != 0)
      && ((strncmp (filename, program, n)) == 0)
      && ((filename[n]) == '/'))
    return (filename + n + 1);
  return (0);
}

/* Whether the program was run as mechanics: by that name, or through
   symbolic links of which one has it (mech -> mechanics -> mit-scheme).  */
static bool
run_as_mechanics_p (void)
{
  char path [PATH_MAX];
  uint32_t size = (sizeof (path));
  int links;
  if ((strcmp ((program_basename ()), "mechanics")) == 0)
    return (true);
  if ((_NSGetExecutablePath (path, (&size))) != 0)
    return (false);
  for (links = 0; (links < 32); links += 1)
    {
      char target [PATH_MAX];
      ssize_t n = (readlink (path, target, ((sizeof (target)) - 1)));
      char * slash = (strrchr (path, '/'));
      size_t folder = ((slash == 0) ? 0 : ((slash + 1) - path));
      if (n < 0)
	return (false);
      (target[n]) = '\0';
      if ((target[0]) == '/')
	folder = 0;
      if ((folder + n) >= (sizeof (path)))
	return (false);
      memcpy ((path + folder), target, (n + 1));
      slash = (strrchr (path, '/'));
      if ((strcmp (((slash == 0) ? path : (slash + 1)), "mechanics")) == 0)
	return (true);
    }
  return (false);
}

/* The band to start with, when the program has it: the one --band
   names, if there is no such file, or else mechanics.com if it was run
   as mechanics, all.com if not.  0 means to look for the band as MIT
   Scheme always has: the program has none, or MITSCHEME_BAND names
   one.  */
const char *
embedded_band (const char * requested)
{
  const char * band = requested;
  find_archive ();
  if (archive == 0)
    return (0);
  if (band == 0)
    {
      if ((getenv ("MITSCHEME_BAND")) != 0)
	return (0);
      band = ((run_as_mechanics_p ()) ? "mechanics.com" : "all.com");
    }
  else if ((OS_file_access (band, 4)) || ((search_for_library_file (band)) != 0))
    return (0);
  if ((embedded_file (band, 0)) == 0)
    return (0);
  {
    const char * program = (executable_pathname ());
    char * pathname = (OS_malloc ((strlen (program)) + (strlen (band)) + 2));
    strcpy (pathname, program);
    strcat (pathname, "/");
    strcat (pathname, band);
    return (pathname);
  }
}

DEFINE_PRIMITIVE ("EMBEDDED-FILE", Prim_embedded_file, 1, 1,
  "(NAME)\n\
The contents of the file NAME built into the program, as a bytevector,\n\
or #F if there is none.")
{
  PRIMITIVE_HEADER (1);
  {
    size_t size;
    const void * data = (embedded_file ((STRING_ARG (1)), (&size)));
    if (data == 0)
      PRIMITIVE_RETURN (SHARP_F);
    {
      SCHEME_OBJECT result = (allocate_bytevector (size));
      memcpy ((BYTEVECTOR_POINTER (result)), data, size);
      PRIMITIVE_RETURN (result);
    }
  }
}

/* Calls PROCEDURE on the name of each file in the archive.  */
static void
for_each_embedded_name (void (*procedure) (const char *))
{
  const uint8_t * scan;
  const uint8_t * end;
  find_archive ();
  scan = archive;
  end = (archive + archive_size);
  while (((scan + 512) <= end) && ((scan[0]) != '\0'))
    {
      size_t n = (octal ((scan + 124), 12));
      char type = (scan[156]);
      if ((type == '0') || (type == '\0'))
	{
	  char name [257];
	  const char * prefix = ((const char *) (scan + 345));
	  name[0] = '\0';
	  if ((prefix[0]) != '\0')
	    {
	      strncat (name, prefix, 155);
	      strcat (name, "/");
	    }
	  strncat (name, ((const char *) scan), 100);
	  procedure (name);
	}
      scan += (512 + (((n + 511) / 512) * 512));
    }
}

static unsigned long names_words;
static SCHEME_OBJECT names_list;

static void
count_name (const char * name)
{
  names_words += (2 + (os_string_words (name)));
}

static void
add_name (const char * name)
{
  names_list = (cons ((char_pointer_to_string_no_gc (name)), names_list));
}

DEFINE_PRIMITIVE ("EMBEDDED-FILE-NAMES", Prim_embedded_file_names, 0, 0,
  "()\n\
The names of the files built into the program, as a list of strings.")
{
  PRIMITIVE_HEADER (0);
  names_words = 0;
  for_each_embedded_name (count_name);
  Primitive_GC_If_Needed (names_words);
  names_list = EMPTY_LIST;
  for_each_embedded_name (add_name);
  PRIMITIVE_RETURN (names_list);
}

DEFINE_PRIMITIVE ("EXECUTABLE-PATHNAME", Prim_executable_pathname, 0, 0,
  "()\n\
The file name of the program, with symbolic links resolved.")
{
  PRIMITIVE_HEADER (0);
  PRIMITIVE_RETURN (char_pointer_to_string (executable_pathname ()));
}
