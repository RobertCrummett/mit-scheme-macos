/* -*-C-*-

Copyright (C) 1986, 1987, 1988, 1989, 1990, 1991, 1992, 1993, 1994,
    1995, 1996, 1997, 1998, 1999, 2000, 2001, 2002, 2003, 2004, 2005,
    2006, 2007, 2008, 2009, 2010, 2011, 2012, 2013, 2014, 2015, 2016,
    2017, 2018, 2019, 2020, 2021, 2022 Massachusetts Institute of
    Technology

This file is part of MIT/GNU Scheme.

MIT/GNU Scheme is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or (at
your option) any later version.

MIT/GNU Scheme is distributed in the hope that it will be useful, but
WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
General Public License for more details.

You should have received a copy of the GNU General Public License
along with MIT/GNU Scheme; if not, write to the Free Software
Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301,
USA.

*/

/* Command-line option processing */

#include <ctype.h>
#include "scheme.h"
#include "fasl.h"
#include "osenv.h"
#include "osfs.h"
#include "uxtop.h"
#include "option.h"
#include <sys/stat.h>

#define xfree(p) OS_free ((void *) (p))

#ifdef HAVE_UNISTD_H
#  include <unistd.h>
#endif

#ifdef __WIN32__
#  include <io.h>
#  include "nt.h"
#  include "ntio.h"
#endif

#if defined(__WIN32__)
#  define DOS_LIKE_FILENAMES
#endif

#ifndef SUB_DIRECTORY_DELIMITER
#  ifdef DOS_LIKE_FILENAMES
#    define SUB_DIRECTORY_DELIMITER '\\'
#  else
#    define SUB_DIRECTORY_DELIMITER '/'
#  endif
#endif

#ifndef PATH_DELIMITER
#  ifdef DOS_LIKE_FILENAMES
#    define PATH_DELIMITER ';'
#  else
#    define PATH_DELIMITER ':'
#  endif
#endif

#ifndef QUOTE_CHAR
#  ifdef DOS_LIKE_FILENAMES
#    define QUOTE_CHAR (-1)
#  else
#    define QUOTE_CHAR '\\'
#  endif
#endif

#ifdef DOS_LIKE_FILENAMES
#  define FILE_ABSOLUTE(filename)			\
     ((((filename) [0]) == SUB_DIRECTORY_DELIMITER)	\
      || (((filename) [1]) == ':'))
#else
#  define FILE_ABSOLUTE(filename) (((filename) [0]) == SUB_DIRECTORY_DELIMITER)
#endif

#define FILE_READABLE(filename) (OS_file_access ((filename), 4))

static bool option_summary;

static const char * option_raw_library;
static const char * option_raw_band;
static const char * option_raw_heap;
static const char * option_raw_constant;
static const char * option_raw_stack;
static const char * option_raw_prepend;

/* Command-line arguments */
int option_saved_argc;
const char ** option_saved_argv;
int option_unused_argc;
const char ** option_unused_argv;
const char * option_script;		/* the script to run, or 0 */

/* Boolean options */
bool option_emacs_subprocess;
bool option_force_interactive;
bool option_disable_core_dump;
bool option_batch_mode;
bool option_show_version;
bool option_show_help;
#ifdef __APPLE__
  bool option_macosx_application;
#endif

/* String options */
const char ** option_library_path = 0;
const char * option_band_file = 0;
const char * option_fasl_file = 0;

/* Numeric options */
unsigned long option_heap_size;
unsigned long option_constant_size;
unsigned long option_stack_size;

#ifndef LIBRARY_PATH_VARIABLE
#  define LIBRARY_PATH_VARIABLE "MITSCHEME_LIBRARY_PATH"
#endif

#ifndef BAND_VARIABLE
#  define BAND_VARIABLE "MITSCHEME_BAND"
#endif

#ifndef DEFAULT_STD_BAND
#  define DEFAULT_STD_BAND "all.com"
#endif

const char *
program_basename (void)
{
  const char * slash = (strrchr (scheme_program_name, '/'));
  return ((slash == 0) ? scheme_program_name : (slash + 1));
}

/* A script that cannot be read stops Scheme at once, plainly.  */
static void
check_script (const char * name)
{
  struct stat s;
  FILE * f;
  if (((stat (name, (&s))) == 0) && (S_ISDIR (s.st_mode)))
    {
      outf_fatal ("%s: can't run %s: it is a folder\n",
		  (program_basename ()), name);
      termination_usage_error ();
    }
  f = (fopen (name, "r"));
  if (f == 0)
    {
      outf_fatal ("%s: can't run %s: %s\n",
		  (program_basename ()), name, (strerror (errno)));
      termination_usage_error ();
    }
  fclose (f);
}

/* What MIT's scmutils release in src/scmutils is called.  */
#define SCMUTILS_VERSION "20230902"

void
print_help (void)
{
  outf_console ("\
Usage: mit-scheme [OPTION ...] [FILE [ARG ...]]\n\
\n\
  mit-scheme               the REPL\n\
  mechanics                the REPL with scmutils (SICM); a link to mit-scheme\n\
  mit-scheme FILE ARG ...  run FILE, with the ARGs as (command-line-arguments);\n\
                           on an error, prints FILE:LINE: message and exits 14\n\
\n\
Options, in any order before FILE:\n\
  --load FILE ...    load the FILEs, then start the REPL\n\
  --eval EXPR ...    evaluate the EXPRs, then start the REPL\n\
  --args ARG ...     add the ARGs to (command-line-arguments)\n\
  --quiet            no banner; reading a pipe or file, an error exits with 14\n\
  --debug            on an error in a script or with --quiet, enter the REPL\n\
  --no-init-file     do not load ~/.scheme.init\n\
  --heap BLOCKS      more memory, in 8 KB blocks: --heap 200000 adds 1.6 GB\n\
  --lsp              a language server for editors, on stdin and stdout\n\
  --version, --help\n\
Also: --band FILE, --library PATH, --stack BLOCKS, --interactive, --emacs.\n\
\n\
Example: mechanics orbit.scm 0.1\n\
  (or ./orbit.scm 0.1, if its first line is #!/usr/bin/env mechanics)\n\
In the REPL, (help) shows how to explore: (apropos \"name\"), (pa procedure),\n\
(pp procedure), and in mechanics (source 'name).\n");
  outf_flush_console ();
}

#ifndef DEFAULT_HEAP_SIZE
#  if SIZEOF_UNSIGNED_LONG == 8
#    define DEFAULT_HEAP_SIZE 16384
#  else
#    define DEFAULT_HEAP_SIZE 3072
#  endif
#endif

#ifndef HEAP_SIZE_VARIABLE
#  define HEAP_SIZE_VARIABLE "MITSCHEME_HEAP_SIZE"
#endif

#ifndef DEFAULT_CONSTANT_SIZE
#  define DEFAULT_CONSTANT_SIZE 1024
#endif

#ifndef MINIMUM_FASL_CONSTANT
#  define MINIMUM_FASL_CONSTANT (DEFAULT_CONSTANT_SIZE * 2)
#endif

#ifndef DEFAULT_STACK_SIZE
#  define DEFAULT_STACK_SIZE 1024
#endif

#ifndef STACK_SIZE_VARIABLE
#  define STACK_SIZE_VARIABLE "MITSCHEME_STACK_SIZE"
#endif

static int
string_compare_ci (const char * string1, const char * string2)
{
  const char * scan1 = string1;
  unsigned int length1 = (strlen (string1));
  const char * scan2 = string2;
  unsigned int length2 = (strlen (string2));
  unsigned int length = ((length1 < length2) ? length1 : length2);
  const char * end1 = (scan1 + length);
  const char * end2 = (scan2 + length);
  while ((scan1 < end1) && (scan2 < end2))
    {
      int c1 = (*scan1++);
      int c2 = (*scan2++);
      if (islower (c1))
	{
	  if (! (islower (c2)))
	    c1 = (toupper (c1));
	}
      else
	{
	  if (islower (c2))
	    c2 = (toupper (c2));
	}
      if (c1 != c2)
	return ((c1 < c2) ? (-1) : 1);
    }
  return
    ((length1 == length2)
     ? 0
     : ((length1 < length2) ? (-1) : 1));
}

static char *
string_copy (const char * s)
{
  char * result = (OS_malloc ((strlen (s)) + 1));
  strcpy (result, s);
  return (result);
}

static char *
string_copy_limited (const char * s, const char * e)
{
  unsigned int n_chars = (e - s);
  char * result = (OS_malloc (n_chars + 1));
  strncpy (result, s, n_chars);
  result[n_chars] = '\0';
  return (result);
}

static bool
must_quote_char_p (int c)
{
  return ((c == QUOTE_CHAR) || (c == PATH_DELIMITER));
}

static unsigned int
strlen_after_quoting (const char * s)
{
  const char * scan = s;
  unsigned int n_chars = 0;
  while (true)
    {
      int c = (*scan++);
      if (c == '\0')
	return n_chars;
      if (must_quote_char_p (c))
	n_chars += 1;
      n_chars += 1;
    }
}

static char *
quote_string (const char * s)
{
  const char * scan_in = s;
  char * result = (OS_malloc ((strlen_after_quoting (s)) + 1));
  char * scan_out = result;
  while (true)
    {
      int c = (*scan_in++);
      if (c == '\0')
	break;
      if (must_quote_char_p (c))
	(*scan_out++) = QUOTE_CHAR;
      (*scan_out++) = c;
    }
  (*scan_out) = '\0';
  return result;
}

static unsigned int
strlen_after_unquoting (const char * s)
{
  const char * scan = s;
  unsigned int n_chars = 0;
  while (true)
    {
      int c = (*scan++);
      if (c == QUOTE_CHAR)
	c = (*scan++);
      if (c == '\0')
	return n_chars;
      n_chars += 1;
    }
}

static char *
unquote_string (const char * s)
{
  const char * scan_in = s;
  char * result = (OS_malloc ((strlen_after_unquoting (s)) + 1));
  char * scan_out = result;
  while (true)
    {
      int c = (*scan_in++);
      if (c == QUOTE_CHAR)
	c = (*scan_in++);
      (*scan_out++) = c;
      if (c == '\0')
	return result;
    }
}

struct option_descriptor
{
  const char * option;
  bool argument_p;
  void * value_cell;
};

static void
option_argument (const char * option, bool argument_p, void * value_cell)
{
  struct option_descriptor descriptor;
  (descriptor . option) = option;
  (descriptor . argument_p) = argument_p;
  (descriptor . value_cell) = value_cell;
  obstack_grow ((&scratch_obstack), (&descriptor), (sizeof (descriptor)));
}

/* The runtime's options, as runtime/command-line.scm has them: those
   before the 0 take as arguments all that follow, up to the next
   option.  */
static const char * runtime_options []
  = { "load", "eval", "args", 0,
      "no-init-file", "suspend-file", "no-suspend-file", "help", "version",
      "debug", "lsp", 0 };

/* 0 if OPTION is not one of the runtime's, else 1 or (with arguments) 2.  */
static int
runtime_option_kind (const char * option)
{
  const char ** scan = runtime_options;
  int kind = 2;
  for (; (kind > 0); kind -= 1, scan += 1)
    for (; ((*scan) != 0); scan += 1)
      if ((strcmp (option, (*scan))) == 0)
	return (kind);
  return (0);
}


/* The edit distance of A and B, at most 99.  */
static unsigned int
edit_distance (const char * a, const char * b)
{
  unsigned int row [100];
  size_t n = (strlen (b));
  size_t i;
  size_t j;
  if (n > 98)
    return (99);
  for (j = 0; (j <= n); j += 1)
    (row[j]) = j;
  for (i = 1; ((a[i - 1]) != '\0'); i += 1)
    {
      unsigned int diagonal = (row[0]);
      (row[0]) = i;
      for (j = 1; (j <= n); j += 1)
	{
	  unsigned int above = (row[j]);
	  unsigned int best = (diagonal + (((a[i - 1]) == (b[j - 1])) ? 0 : 1));
	  if ((above + 1) < best)
	    best = (above + 1);
	  if (((row[j - 1]) + 1) < best)
	    best = ((row[j - 1]) + 1);
	  (row[j]) = best;
	  diagonal = above;
	}
    }
  return (((row[n]) > 99) ? 99 : (row[n]));
}

/* How unlike OPTION the option NAME is: 1 if OPTION begins it, else the
   edit distance; 99 for the options not to suggest.  */
static unsigned int
option_score (const char * option, const char * name)
{
  static const char * hidden []
    = { "compiler", "edwin", "large", "utab", "utabmd", "option-summary",
	"macosx-application", "silent", "batch-mode", 0 };
  size_t length = (strlen (option));
  const char ** scan;
  for (scan = hidden; ((*scan) != 0); scan += 1)
    if ((strcmp ((*scan), name)) == 0)
      return (99);
  return (((strncmp (option, name, length)) == 0)
	  ? 1
	  : (edit_distance (option, name)));
}

/* Whether TEXT, as "--a or --b", has NAME (--help and --version are
   the microcode's and the runtime's).  */
static bool
option_listed_p (const char * text, const char * name)
{
  size_t n = (strlen (name));
  const char * scan = text;
  while ((scan = (strstr (scan, "--"))) != 0)
    {
      scan += 2;
      if (((strncmp (scan, name, n)) == 0)
	  && (((scan[n]) == '\0') || ((scan[n]) == ' ')))
	return (true);
    }
  return (false);
}

/* The options most like OPTION, of the microcode's (DESCRIPTORS up to
   END) and the runtime's, if within two edits: as "--heap or --help",
   or "" if none is.  */
static const char *
closest_options (const char * option,
		 struct option_descriptor * descriptors,
		 struct option_descriptor * end)
{
  static char text [100];
  const char * names [100];
  unsigned int n_names = 0;
  unsigned int best = 3;
  unsigned int i;
  const char ** scan;
  struct option_descriptor * d;
  /* runtime_options is two lists, each ended by 0.  */
  for (scan = runtime_options; ((*scan) != 0); scan += 1)
    (names[n_names++]) = (*scan);
  for (scan += 1; ((*scan) != 0); scan += 1)
    (names[n_names++]) = (*scan);
  for (d = descriptors; ((d < end) && (n_names < 100)); d += 1)
    (names[n_names++]) = (d->option);
  for (i = 0; (i < n_names); i += 1)
    {
      unsigned int score = (option_score (option, (names[i])));
      if (score < best)
	best = score;
    }
  (text[0]) = '\0';
  if (best > 2)
    return (text);
  for (i = 0; (i < n_names); i += 1)
    if (((option_score (option, (names[i]))) == best)
	&& (!option_listed_p (text, (names[i])))
	&& ((strlen (text)) + (strlen (names[i])) + 8) < (sizeof (text)))
      {
	if ((text[0]) != '\0')
	  strcat (text, " or ");
	strcat (text, "--");
	strcat (text, (names[i]));
      }
  return (text);
}

/* As option-keyword? in runtime/command-line.scm.  */
static bool
option_keyword_p (const char * argument)
{
  return (((argument[0]) == '-') && ((argument[1]) != '\0'));
}

/* The microcode's options are taken from anywhere before the script or
   "--", and the rest is left in order for the runtime.  (Upstream
   stopped at the first option it did not know, so in "--no-init-file
   --quiet" the --quiet reached the runtime, which only warned.)  The
   first argument that is not an option, nor an argument of one, names a
   script: the arguments after it are its own, and it runs in batch
   mode.  An option that neither the microcode nor the runtime knows is
   an error.  */
static void
parse_options (int argc, const char ** argv)
{
  const char ** scan_argv = (argv + 1);
  const char ** end_argv = (scan_argv + (argc - 1));
  const char ** unused = (OS_malloc ((argc + 1) * (sizeof (char *))));
  int n_unused = 0;
  unsigned int n_descriptors
    = ((obstack_object_size (&scratch_obstack))
       / (sizeof (struct option_descriptor)));
  struct option_descriptor * descriptors = (obstack_finish (&scratch_obstack));
  struct option_descriptor * end_desc = (descriptors + n_descriptors);
  struct option_descriptor * scan_desc;
  for (scan_desc = descriptors; (scan_desc < end_desc); scan_desc += 1)
    if (scan_desc->argument_p)
      {
	const char ** value_cell = (scan_desc->value_cell);
	if (value_cell != 0)
	  (*value_cell) = 0;
      }
    else
      {
	bool * value_cell = (scan_desc->value_cell);
	if (value_cell != 0)
	  (*value_cell) = false;
      }
  while (scan_argv < end_argv)
    {
      const char * argument = (*scan_argv);
      const char * option = argument;
      if ((strcmp (argument, "--")) == 0)
	break;
      if (!option_keyword_p (argument))
	{
	  option_script = argument;
	  option_batch_mode = true;
	  break;
	}
      option += (((option[1]) == '-') ? 2 : 1);
      scan_argv += 1;
      for (scan_desc = descriptors; (scan_desc < end_desc); scan_desc += 1)
	if ((string_compare_ci (option, (scan_desc->option))) == 0)
	  {
	    if (scan_desc->argument_p)
	      {
		const char ** value_cell = (scan_desc->value_cell);
		if (scan_argv < end_argv)
		  {
		    if (value_cell != 0)
		      (*value_cell) = (*scan_argv++);
		  }
		else
		  {
		    outf_fatal ("%s: --%s needs an argument (see %s --help)\n",
				(program_basename ()), option,
				(program_basename ()));
		    termination_usage_error ();
		  }
	      }
	    else
	      {
		bool * value_cell = (scan_desc->value_cell);
		if (value_cell != 0)
		  (*value_cell) = true;
	      }
	    break;
	  }
      /* Pass --version and --help through to the band, sort of. */
      if ((scan_desc == end_desc)
	  || ((string_compare_ci (option, "version")) == 0)
	  || ((string_compare_ci (option, "help")) == 0))
	{
	  int kind = (runtime_option_kind (option));
	  if ((scan_desc == end_desc) && (kind == 0))
	    {
	      const char * like
		= (closest_options (option, descriptors, end_desc));
	      outf_fatal ("%s: unknown option %s", (program_basename ()), argument);
	      if ((like[0]) != '\0')
		outf_fatal ("; did you mean %s?", like);
	      outf_fatal (" (see %s --help)\n", (program_basename ()));
	      termination_usage_error ();
	    }
	  (unused[n_unused++]) = argument;
	  /* The language server's standard output is the editor's: no
	     banner.  */
	  if ((string_compare_ci (option, "lsp")) == 0)
	    option_batch_mode = true;
	  if ((scan_desc == end_desc) && (kind == 2))
	    while ((scan_argv < end_argv) && (!option_keyword_p (*scan_argv)))
	      (unused[n_unused++]) = (*scan_argv++);
	}
    }
  obstack_free ((&scratch_obstack), descriptors);
  while (scan_argv < end_argv)
    (unused[n_unused++]) = (*scan_argv++);
  (unused[n_unused]) = 0;

  option_saved_argc = argc;
  option_saved_argv = argv;
  option_unused_argc = n_unused;
  option_unused_argv = unused;
}

static void
parse_standard_options (int argc, const char ** argv)
{
  option_argument ("band", true, (&option_raw_band));
  option_argument ("batch-mode", false, (&option_batch_mode));
  option_argument ("constant", true, (&option_raw_constant));
  option_argument ("emacs", false, (&option_emacs_subprocess));
  option_argument ("fasl", true, (&option_fasl_file));
  option_argument ("heap", true, (&option_raw_heap));
  option_argument ("help", false, (&option_show_help));
  option_argument ("interactive", false, (&option_force_interactive));
  option_argument ("library", true, (&option_raw_library));
#ifdef __APPLE__
  option_argument ("macosx-application", false, (&option_macosx_application));
#endif
  option_argument ("nocore", false, (&option_disable_core_dump));
  option_argument ("option-summary", false, (&option_summary));
  option_argument ("prepend-library", true, (&option_raw_prepend));
  option_argument ("quiet", false, (&option_batch_mode));
  option_argument ("silent", false, (&option_batch_mode));
  option_argument ("stack", true, (&option_raw_stack));
  option_argument ("version", false, (&option_show_version));

  /* These are deprecated: */
  option_argument ("compiler", false, 0);
  option_argument ("edwin", false, 0);
  option_argument ("large", false, 0);
  option_argument ("utab", true, 0);
  option_argument ("utabmd", true, 0);

  parse_options (argc, argv);
}

static const char *
standard_string_option (const char * option,
			const char * variable,
			const char * defval)
{
  if (option != 0)
    return (option);
  {
    const char * t = (getenv (variable));
    return ((t != 0) ? t : defval);
  }
}

static unsigned long
standard_numeric_option (const char * option,
			 const char * optval,
			 const char * variable,
			 unsigned long defval)
{
  if (optval != 0)
    {
      char * end;
      unsigned long n = (strtoul (optval, (&end), 0));;
      if ((end == optval) || ((*end) != '\0'))
	{
	  outf_fatal ("%s: --%s needs a whole number, not %s\n",
		      (program_basename ()), option, optval);
	  termination_usage_error ();
	}
      return (n);
    }
  if (variable != 0)
    {
      const char * t = (getenv (variable));
      if (t != 0)
	{
	  char * end;
	  unsigned long n = (strtoul (t, (&end), 0));;
	  if ((end == t) || ((*end) != '\0'))
	    {
	      outf_fatal ("%s: %s=%s is not a number of blocks;"
			  " unset it, or make it a whole number\n",
			  (program_basename ()), variable, t);
	      termination_usage_error ();
	    }
	  return (n);
	}
    }
  return (defval);
}

static const char *
get_wd (void)
{
  const char * wd = (OS_working_dir_pathname ());
  unsigned int len = (strlen (wd));
  if ((wd [len - 1]) == SUB_DIRECTORY_DELIMITER)
    len -= 1;
  {
    char * result = (OS_malloc (len + 1));
    char * scan_result = result;
    const char * scan_wd = wd;
    const char * end_wd = (scan_wd + len);
    while (scan_wd < end_wd)
      (*scan_result++) = (*scan_wd++);
    (*scan_result) = '\0';
    return (result);
  }
}

static const char *
find_path_delimiter (const char * s)
{
  const char * scan = s;
  while (true)
    {
      int c = (*scan++);
      if (c == PATH_DELIMITER)
	return (scan - 1);
      if (c == QUOTE_CHAR)
	c = (*scan++);
      if (c == '\0')
	return 0;
    }
}

static const char **
parse_path_string (const char * path)
{
  const char * start = path;
  /* It is important that this get_wd be called here to make sure that
     the unix getcwd is called now, before it allocates heap space.
     This is because getcwd forks off a new process and we want to do
     that before the scheme process gets too big.  */
  const char * wd = (get_wd ());
  unsigned int lwd = (strlen (wd));
  while (true)
    {
      const char * delim = (find_path_delimiter (start));
      char * unquoted;
      char * end;
      char * element;
      if (delim != 0)
	{
	  const char * copy = (string_copy_limited (start, delim));
	  unquoted = (unquote_string (copy));
	  xfree (copy);
	}
      else
	unquoted = (unquote_string (start));

      end = (unquoted + (strlen (unquoted)));
      if ((end > unquoted) && ((* (end - 1)) == SUB_DIRECTORY_DELIMITER))
	(*--end) = '\0';
      if (FILE_ABSOLUTE (unquoted))
	element = unquoted;
      else
	{
	  if ((*unquoted) == '\0')
	    element = (string_copy (wd));
	  else
	    {
	      element = (OS_malloc (lwd + (strlen (unquoted)) + 2));
	      strcpy (element, wd);
	      end = (element + lwd);
	      (*end++) = SUB_DIRECTORY_DELIMITER;
	      strcpy (end, unquoted);
	    }
	  xfree (unquoted);
	}
      obstack_ptr_grow ((&scratch_obstack), element);
      if (delim == 0)
	break;
      start = (delim + 1);
    }
  obstack_ptr_grow ((&scratch_obstack), 0);
  if (wd != 0)
    xfree (wd);
  {
    unsigned int n_bytes = (obstack_object_size (&scratch_obstack));
    const char ** elements = (obstack_finish (&scratch_obstack));
    const char ** scan = elements;
    const char ** end = (scan + (n_bytes / (sizeof (char *))));
    const char ** result = (OS_malloc (n_bytes));
    const char ** scan_result = result;
    while (scan < end)
      (*scan_result++) = (*scan++);
    obstack_free ((&scratch_obstack), elements);
    return (result);
  }
}

static void
free_parsed_path (const char ** path)
{
  const char ** scan = path;
  while (1)
    {
      const char * element = (*scan++);
      if (element == 0)
	break;
      xfree (element);
    }
  xfree (path);
}

static char *
add_to_library_path (const char * new_dir, const char * library_path)
{
  const char * quoted_dir = (quote_string (new_dir));
  unsigned int quoted_dir_len = (strlen (quoted_dir));
  char * result = (OS_malloc (quoted_dir_len + (strlen (library_path)) + 2));
  char * end = (result + quoted_dir_len);
  strcpy (result, quoted_dir);
  (*end++) = PATH_DELIMITER;
  strcpy (end, library_path);
  xfree (quoted_dir);
  return (result);
}

const char *
search_for_library_file (const char * filename)
{
  unsigned int flen = (strlen (filename));
  const char ** scan_path = option_library_path;
  while (1)
    {
      const char * directory = (*scan_path++);
      unsigned int dlen;
      const char * fullname;
      if (directory == 0)
	return (0);
      dlen = (strlen (directory));
      if (dlen > 0)
	{
	  obstack_grow ((&scratch_obstack), directory, dlen);
	  obstack_1grow ((&scratch_obstack), SUB_DIRECTORY_DELIMITER);
	}
      obstack_grow ((&scratch_obstack), filename, flen);
      obstack_1grow ((&scratch_obstack), '\0');
      fullname = (obstack_finish (&scratch_obstack));
      if (FILE_READABLE (fullname))
	{
	  const char * result = (string_copy (fullname));
	  obstack_free ((&scratch_obstack), ((char *) fullname));
	  return (result);
	}
      obstack_free ((&scratch_obstack), ((char *) fullname));
    }
}

/* VARIABLE, if not 0, is the environment variable that gave FILENAME,
   for the message if it is not found.  */
const char *
search_path_for_file (const char * option,
		      const char * variable,
		      const char * filename,
		      bool default_p,
		      bool fail_p)
{
  const char * result = (search_for_library_file (filename));
  if (result != 0)
    return (result);
  if (!fail_p)
    return (filename);
  else
    {
      const char ** scan_path = option_library_path;
      const char * separator = (default_p ? "" : " or ");
      outf_fatal ("%s: can't find %s", (program_basename ()), filename);
      if (variable != 0)
	outf_fatal (" (%s)", variable);
      else if (option != 0)
	outf_fatal (" (--%s)", option);
      outf_fatal (" in ");
      if (!default_p)
	outf_fatal ("the current folder");
      while (1)
	{
	  const char * element = (*scan_path++);
	  if (element == 0)
	    break;
	  outf_fatal ("%s%s", separator, element);
	  separator = " or ";
	}
      if ((option != 0) && ((strcmp (option, "band")) == 0))
	{
	  if (variable != 0)
	    outf_fatal ("; unset %s to use the band built in", variable);
	  else
	    outf_fatal ("; leave out --band to use the band built in");
	}
      outf_fatal ("\n");
      termination_usage_error ();
      /*NOTREACHED*/
      return (0);
    }
}

static const char *
standard_filename_option (const char * option,
			  const char * optval,
			  const char * variable,
			  const char * defval,
			  bool fail_p)
{
  if (optval != 0)
    {
      if (FILE_READABLE (optval))
	return (string_copy (optval));
      if (FILE_ABSOLUTE (optval))
	{
	  if (fail_p)
	    {
	      outf_fatal ("%s: can't read %s (--%s): %s\n",
			  (program_basename ()), optval, option,
			  (strerror (errno)));
	      termination_usage_error ();
	    }
	  return (string_copy (optval));
	}
      return (search_path_for_file (option, 0, optval, false, fail_p));
    }
  {
    const char * filename = (getenv (variable));
    const char * from = ((filename != 0) ? variable : 0);
    if (filename == 0)
      filename = defval;
    if (FILE_ABSOLUTE (filename))
      {
	if ((! (FILE_READABLE (filename))) && fail_p && (from != 0))
	  {
	    outf_fatal ("%s: can't read %s (%s): %s\n",
			(program_basename ()), filename, from,
			(strerror (errno)));
	    termination_usage_error ();
	  }
	if ((! (FILE_READABLE (filename))) && fail_p)
	  {
	    outf_fatal ("%s: can't read default file %s for option --%s.\n",
			scheme_program_name, filename, option);
	    termination_init_error ();
	  }
	return (string_copy (filename));
      }
    else
      return (search_path_for_file (option, from, filename, true, fail_p));
  }
}

static void
conflicting_options (const char * option1, const char * option2)
{
  outf_fatal ("%s: can't specify both options --%s and --%s.\n",
	      scheme_program_name, option1, option2);
  termination_init_error ();
}

#define SCHEME_WORDS_TO_BLOCKS(n) (((n) + 1023) / 1024)

static int
read_band_sizes (const char * filename,
		 unsigned long * constant_size,
		 unsigned long * heap_size)
{
  fasl_file_handle_t handle;
  fasl_header_t h;
  bool ok;

  if (!open_fasl_input_file (filename, (&handle)))
    return (0);
  ok = (read_fasl_header ((&h), handle));
  if (! ((close_fasl_input_file (handle)) && ok))
    return (0);
  if ((check_fasl_version (&h)) != FASL_FILE_FINE)
    return (0);
  if ((check_fasl_cc_version ((&h),
			      COMPILER_INTERFACE_VERSION,
			      COMPILER_PROCESSOR_TYPE))
      != FASL_FILE_FINE)
    return (0);
  (*constant_size) = (SCHEME_WORDS_TO_BLOCKS (FASLHDR_CONSTANT_SIZE (&h)));
  (*heap_size) = (SCHEME_WORDS_TO_BLOCKS (FASLHDR_HEAP_SIZE (&h)));
  return (1);
}

static void
describe_boolean_option (const char * name, int value)
{
  outf_fatal ("  %s: %s\n", name, (value ? "yes" : "no"));
}

static void
describe_string_option (const char * name, const char * value)
{
  outf_fatal ("  %s: %s\n", name, value);
}

static void
describe_size_option (const char * name, unsigned int value)
{
  outf_fatal ("  %s size: %d\n", name, value);
}

static void
describe_path_option (const char * name, const char ** value)
{
  outf_fatal ("  %s: ", name);
  {
    const char ** scan = value;
    outf_fatal ("%s", (*scan++));
    while (1)
      {
	const char * element = (*scan++);
	if (element == 0) break;
	outf_fatal (":%s", element);
      }
  }
  outf_fatal ("\n");
}

static void
describe_options (void)
{
  outf_fatal ("Summary of configuration options:\n");
  describe_size_option ("heap", option_heap_size);
  describe_size_option ("constant-space", option_constant_size);
  describe_size_option ("stack", option_stack_size);
  describe_path_option ("library path", option_library_path);
  if (option_fasl_file != 0)
    describe_string_option ("FASL file", option_fasl_file);
  else
    describe_string_option ("band", option_band_file);
  describe_boolean_option ("emacs subprocess", option_emacs_subprocess);
  describe_boolean_option ("force interactive", option_force_interactive);
  describe_boolean_option ("disable core dump", option_disable_core_dump);
  describe_boolean_option ("suppress noise", option_batch_mode);
  if (option_unused_argc == 0)
    outf_fatal ("  no unused arguments\n");
  else
    {
      const char ** scan = option_unused_argv;
      const char ** end = (scan + option_unused_argc);
      outf_fatal ("  unused arguments:");
      while (scan < end)
	outf_fatal (" %s", (*scan++));
      outf_fatal ("\n");
    }
}

void
read_command_line_options (int argc, const char ** argv)
{
  bool band_sizes_valid = false;
  unsigned long band_constant_size = 0;
  unsigned long band_heap_size = 0;
  const char * library_path;
  const char * default_library_path = (executable_directory ());

  parse_standard_options (argc, argv);

  if (option_library_path != 0)
    free_parsed_path (option_library_path);
#ifdef __APPLE__
  const char * main_bundle_path = (macosx_main_bundle_dir ());
  if (main_bundle_path != 0)
    {
      default_library_path =
	(add_to_library_path (main_bundle_path, default_library_path));
      xfree (main_bundle_path);
    }
#endif
  library_path = standard_string_option (option_raw_library,
					 LIBRARY_PATH_VARIABLE,
					 default_library_path);
  if (option_raw_prepend != NULL)
    {
      const char * new_path;
      new_path = add_to_library_path (option_raw_prepend, library_path);
      library_path = new_path;
    }
  option_library_path = parse_path_string (library_path);

  if (option_band_file != 0)
    {
      xfree (option_band_file);
      option_band_file = 0;
    }
  if (option_fasl_file != 0)
    {
      if (option_raw_band != 0)
	conflicting_options ("fasl", "band");
#ifndef CC_IS_C
      if (!FILE_READABLE (option_fasl_file))
	{
	  /* Kludge; FILE_READABLE doesn't work right for this case.  */
	  outf_fatal ("%s: can't read option file: --fasl %s\n",
		   scheme_program_name, option_fasl_file);
	  termination_init_error ();
	}
#endif
    }
  else if ((option_band_file = (embedded_band (option_raw_band))) != 0)
    ;
  else
    {
      const char * default_band = DEFAULT_STD_BAND;
      const char * bands [] =
	{
	  DEFAULT_STD_BAND,
	  "runtime.com",
	  "mechanics.com",
	  "edwin-mechanics.com",
	  0
	};
      unsigned int i = 0;
      for ( ; ((bands[i]) != 0); i += 1)
	if (search_for_library_file (bands[i]))
	  {
	    default_band = (bands[i]);
	    break;
	  }
      option_band_file
	= (standard_filename_option ("band",
				     option_raw_band,
				     BAND_VARIABLE,
				     default_band,
				     true));
    }
  if (option_band_file != 0)
    band_sizes_valid
      = (read_band_sizes (option_band_file,
			  (&band_constant_size),
			  (&band_heap_size)));

  option_heap_size
    = (standard_numeric_option ("heap",
				option_raw_heap,
				HEAP_SIZE_VARIABLE,
				DEFAULT_HEAP_SIZE));
  if (band_sizes_valid)
    option_heap_size += band_heap_size;
  else if ((option_fasl_file != 0)
	   && (option_heap_size < MINIMUM_FASL_CONSTANT))
    option_heap_size = MINIMUM_FASL_CONSTANT;
  option_constant_size
    = (standard_numeric_option ("constant",
				option_raw_constant,
				0,
				(band_sizes_valid
				 ? band_constant_size
				 : DEFAULT_CONSTANT_SIZE)));
  option_stack_size
    = (standard_numeric_option ("stack",
				option_raw_stack,
				STACK_SIZE_VARIABLE,
				DEFAULT_STACK_SIZE));
  if (option_show_help)
    {
      print_help ();
      exit (0);
    }
  if (option_show_version)
    {
      outf_console ("MIT/GNU Scheme %s, with scmutils %s (as mechanics),"
		    " for macOS on Apple silicon\n",
		    PACKAGE_VERSION, SCMUTILS_VERSION);
      outf_flush_console ();
      exit (0);
    }
  if (option_summary)
    describe_options ();
  if (option_script != 0)
    check_script (option_script);
}
