/* The windows of the 'macos graphics device (device.scm): this program
   run again as "mit-scheme --graphics-server" (microcode/boot.c), which
   Scheme starts and talks to through a pipe.  So the windows keep their
   pictures and stay responsive while Scheme is busy.

   Each window's picture is a bitmap, at the resolution of the sharpest
   screen (2 pixels a point if one is Retina), that commands draw into
   in device coordinates (points, y down); the window shows it scaled to
   its size.  Windows open without taking the keyboard from the
   terminal, and closing one only hides it (the next clear shows it
   again).  Mouse presses are queued until Scheme asks for one, which it
   does every few milliseconds while it waits.  A menu in a window's
   title bar copies or saves the picture.

   Commands come on the standard input, one per line: a name, a window
   number, and arguments; a text argument is the rest of the line.
   Those marked * take a serial number S and answer at once with a line
   on the standard output that starts with it, so that Scheme can tell
   a late answer (to a request it stopped waiting for) from the one it
   wants.

     open N WIDTH HEIGHT X Y TITLE   (X, Y: the window's top left on the
                                     screen; negative from the right or
                                     bottom; -1000000 the system's choice)
     close N         clear N         title N TITLE
     colors N FOREGROUND BACKGROUND  (#xRRGGBB, in decimal)
     pen N STYLE WIDTH MODE          (line style 0-7; drawing mode 0
                                     erase, 1 and 3 draw, 2 complement)
     point N X Y     line N X0 Y0 X1 Y1     text N X Y TEXT
     fill N X0 Y0 X1 Y1 ...          (a polygon)
     clip N X0 Y0 X1 Y1              noclip N
     move N X Y      resize N WIDTH HEIGHT
   * save N S FILENAME  "S ok" or "S error MESSAGE"
   * copy N S           "S ok"
   * button N S         the oldest press: "S X Y BUTTON" (0 left, 1
                        middle or Ctrl-left, 2 right); else "S none", or
                        "S closed" if N is hidden
     discard N          forgets the presses
     press N X Y BUTTON  as if the mouse were pressed there (for tests)
   * sync 0 S           "S ok", once every command before it is done

   With MITSCHEME_GRAPHICS_HIDDEN set, windows are never shown (and the
   window server is not used), for tests; pictures then have 1 pixel a
   point, or MITSCHEME_GRAPHICS_SCALE's number (up to 4).  The program
   ends when its standard input does.  */

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MAX_PRESSES 16
#define DEFAULT_POSITION -1000000

static bool hidden_mode;
static NSMutableDictionary<NSNumber *, id> * pictures;

static void
reply (const char * format, ...)
{
  va_list args;
  va_start (args, format);
  vprintf (format, args);
  va_end (args);
  putchar ('\n');
  fflush (stdout);
}

/* In sRGB, as the bitmap is, so that #FF0000 is saved as #FF0000.  */
static CGColorRef
rgb_color (long rgb)
{
  return (CGColorCreateSRGB ((((rgb >> 16) & 0xFF) / 255.0),
				   (((rgb >> 8) & 0xFF) / 255.0),
				   ((rgb & 0xFF) / 255.0),
				   1.0));
}

/* A picture: its bitmap, its pen, and its window if shown.  */

@class GraphicsView;

@interface GraphicsWindow : NSObject <NSWindowDelegate>
{
@public
  CGContextRef bitmap;
  int width, height;		/* in points */
  CGFloat scale;		/* the bitmap's pixels a point */
  long foreground, background;
  int line_style, drawing_mode;
  CGFloat line_width;
  bool clipped;
  CGRect clip;
  NSMutableArray<NSArray *> * presses;
  bool hidden;
  NSPanel * window;
  GraphicsView * view;
}
@end

@interface GraphicsView : NSView
{
@public
  GraphicsWindow * picture;
}
@end

/* The pixels a point of a new picture: as many as the sharpest screen
   has, so that the picture is sharp on whichever its window is shown
   (on one with fewer, its pixels are averaged).  Without the window
   server, 1, or MITSCHEME_GRAPHICS_SCALE's number.  */
static CGFloat
new_picture_scale (void)
{
  CGFloat scale = 1;
  if (hidden_mode)
    {
      const char * given = (getenv ("MITSCHEME_GRAPHICS_SCALE"));
      if (given != NULL)
	scale = (strtod (given, NULL));
    }
  else
    for (NSScreen * screen in [NSScreen screens])
      scale = (MAX (scale, [screen backingScaleFactor]));
  return (((scale >= 1) && (scale <= 4)) ? scale : 1);
}

static CGContextRef
make_bitmap (int width, int height, CGFloat scale)
{
  CGColorSpaceRef space = (CGColorSpaceCreateWithName (kCGColorSpaceSRGB));
  CGContextRef c
    = (CGBitmapContextCreate (NULL,
			      ((size_t) (width * scale)),
			      ((size_t) (height * scale)),
			      8, 0, space,
			      (kCGImageAlphaPremultipliedFirst
			       | kCGBitmapByteOrder32Host)));
  CGColorSpaceRelease (space);
  if (c == NULL)
    return (NULL);
  /* Points, y down.  */
  CGContextTranslateCTM (c, 0, (height * scale));
  CGContextScaleCTM (c, scale, (- scale));
  CGContextSetTextMatrix (c, (CGAffineTransformMakeScale (1, -1)));
  CGContextSaveGState (c);
  return (c);
}

@implementation GraphicsWindow

- (void) fillBackground
{
  CGContextSaveGState (bitmap);
  CGContextResetClip (bitmap);
  CGColorRef color = (rgb_color (background));
  CGContextSetFillColorWithColor (bitmap, color);
  CGColorRelease (color);
  CGContextFillRect (bitmap, (CGRectMake (0, 0, width, height)));
  CGContextRestoreGState (bitmap);
}

/* The clip rectangle, after the bitmap's state is reset.  */
- (void) applyClip
{
  CGContextRestoreGState (bitmap);
  CGContextSaveGState (bitmap);
  if (clipped)
    CGContextClipToRect (bitmap, clip);
}

/* A new bitmap, NEW_WIDTH by NEW_HEIGHT points at NEW_SCALE pixels a
   point, with what fits of the old picture at its top left.  */
- (void) remakeBitmap: (int) new_width height: (int) new_height
		scale: (CGFloat) new_scale
{
  CGImageRef old = [self image];
  int old_width = width;
  int old_height = height;
  CGContextRelease (bitmap);
  bitmap = (make_bitmap (new_width, new_height, new_scale));
  width = new_width;
  height = new_height;
  scale = new_scale;
  [self fillBackground];
  CGContextSaveGState (bitmap);
  CGContextTranslateCTM (bitmap, 0, old_height);
  CGContextScaleCTM (bitmap, 1, -1);
  /* At another scale, each old pixel becomes a square of new ones: a
     line along an axis stays as sharp.  */
  CGContextSetInterpolationQuality (bitmap, kCGInterpolationNone);
  CGContextDrawImage (bitmap, (CGRectMake (0, 0, old_width, old_height)), old);
  CGContextRestoreGState (bitmap);
  CGImageRelease (old);
  [self applyClip];
}

/* The window is on a screen with more pixels a point than its picture
   (one attached after it opened): what is drawn from now on has them
   too.  */
- (void) windowDidChangeBackingProperties: (NSNotification *) notification
{
  (void) notification;
  CGFloat screen_scale = [window backingScaleFactor];
  if (screen_scale > scale)
    {
      [self remakeBitmap: width height: height scale: screen_scale];
      [self refresh];
    }
}

/* The colour and blend mode for drawing with the current pen.  */
- (void) setPen
{
  CGColorRef color = (rgb_color ((drawing_mode == 0) ? background
				 : (drawing_mode == 2) ? 0xFFFFFF
				 : foreground));
  CGContextSetStrokeColorWithColor (bitmap, color);
  CGContextSetFillColorWithColor (bitmap, color);
  CGColorRelease (color);
  CGContextSetBlendMode (bitmap, ((drawing_mode == 2)
				  ? kCGBlendModeDifference
				  : kCGBlendModeNormal));
  CGContextSetLineWidth (bitmap, line_width);
  CGContextSetLineCap (bitmap, kCGLineCapButt);
  static const CGFloat dash[] = { 6, 3 };
  static const CGFloat dot[] = { 1, 2 };
  static const CGFloat dash_dot[] = { 6, 3, 1, 3 };
  static const CGFloat dash_dot_dot[] = { 6, 3, 1, 3, 1, 3 };
  static const CGFloat * const patterns[]
    = { NULL, dash, dot, dash_dot, dash_dot_dot, dash, dash_dot, dash_dot_dot };
  static const size_t lengths[] = { 0, 2, 2, 4, 6, 2, 4, 6 };
  int style = (((line_style >= 0) && (line_style < 8)) ? line_style : 0);
  CGFloat scaled[6];
  for (size_t i = 0; (i < (lengths[style])); i += 1)
    (scaled[i]) = ((patterns[style])[i] * line_width);
  CGContextSetLineDash (bitmap, 0, scaled, (lengths[style]));
}

- (void) show
{
  if (window != nil)
    [window orderFrontRegardless];
  hidden = false;
}

- (void) refresh
{
  [view setNeedsDisplay: YES];
}

- (BOOL) windowShouldClose: (NSWindow *) sender
{
  (void) sender;
  [window orderOut: nil];
  hidden = true;
  return (NO);
}

- (void) press: (NSPoint) where button: (int) button
{
  if ([presses count] < MAX_PRESSES)
    [presses addObject: @[@(where.x), @(where.y), @(button)]];
}

- (CGImageRef) image
{
  return (CGBitmapContextCreateImage (bitmap));
}

- (void) savePictureAs: (id) sender
{
  (void) sender;
  NSSavePanel * panel = [NSSavePanel savePanel];
  [panel setAllowedContentTypes: @[UTTypePNG]];
  [panel setNameFieldStringValue: @"picture.png"];
  [NSApp activateIgnoringOtherApps: YES];
  [panel beginSheetModalForWindow: window
		completionHandler: ^(NSModalResponse result) {
      if (result == NSModalResponseOK)
	{
	  NSString * error = [self saveTo: [[panel URL] path]];
	  if (error != nil)
	    {
	      NSAlert * alert = [[NSAlert alloc] init];
	      [alert setMessageText: error];
	      [alert runModal];
	    }
	}
    }];
}

- (void) copyPicture: (id) sender
{
  (void) sender;
  CGImageRef image = [self image];
  NSImage * picture = [[NSImage alloc] initWithCGImage: image
						  size: (NSMakeSize (width, height))];
  CGImageRelease (image);
  NSPasteboard * board = [NSPasteboard generalPasteboard];
  [board clearContents];
  [board writeObjects: @[picture]];
}

/* Save the picture, in the format FILENAME's extension names; nil, or
   what went wrong.  */
- (NSString *) saveTo: (NSString *) filename
{
  NSDictionary * types = @{ @"png": @"public.png", @"jpg": @"public.jpeg",
			    @"jpeg": @"public.jpeg", @"tif": @"public.tiff",
			    @"tiff": @"public.tiff", @"gif": @"com.compuserve.gif",
			    @"bmp": @"com.microsoft.bmp" };
  NSString * type = types[[[filename pathExtension] lowercaseString]];
  if (type == nil)
    return (@"a picture's file name ends in .png, .jpg, .tif, .gif or .bmp");
  NSURL * url = [NSURL fileURLWithPath: filename];
  CGImageDestinationRef out
    = (CGImageDestinationCreateWithURL (((__bridge CFURLRef) url),
					((__bridge CFStringRef) type), 1, NULL));
  if (out == NULL)
    return ([NSString stringWithFormat: @"cannot write %@", filename]);
  CGImageRef image = [self image];
  /* Its size in points, so that it shows as large as the window.  */
  NSDictionary * properties
    = @{ ((__bridge NSString *) kCGImagePropertyDPIWidth): @(72 * scale),
	 ((__bridge NSString *) kCGImagePropertyDPIHeight): @(72 * scale) };
  CGImageDestinationAddImage (out, image, ((__bridge CFDictionaryRef) properties));
  CGImageRelease (image);
  bool ok = (CGImageDestinationFinalize (out));
  CFRelease (out);
  return (ok ? nil : [NSString stringWithFormat: @"cannot write %@", filename]);
}

@end

@implementation GraphicsView

- (BOOL) acceptsFirstMouse: (NSEvent *) event
{
  (void) event;
  return (YES);
}

/* The picture covers the view.  So a press is the picture's at once:
   on a view that is not opaque, AppKit can hold it until the mouse is
   released or moved, to see whether it drags the window.  */
- (BOOL) isOpaque
{
  return (YES);
}

- (void) drawRect: (NSRect) dirty
{
  (void) dirty;
  CGImageRef image = [picture image];
  CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
  /* Shown at half its resolution (a Retina picture on a screen that is
     not), a picture at medium quality looks as if drawn at the
     screen's: its pixels are averaged in twos.  High quality smears a
     line one point wide over two pixels.  */
  CGContextSetInterpolationQuality (c, kCGInterpolationMedium);
  CGContextDrawImage (c, (NSRectToCGRect ([self bounds])), image);
  CGImageRelease (image);
}

/* An event's place in the picture, in points, y down.  */
- (NSPoint) pictureLocation: (NSEvent *) event
{
  NSPoint p = [self convertPoint: [event locationInWindow] fromView: nil];
  NSRect b = [self bounds];
  return (NSMakePoint ((p.x * (picture -> width) / b.size.width),
		       ((b.size.height - p.y) * (picture -> height) / b.size.height)));
}

- (void) mouseDown: (NSEvent *) event
{
  [picture press: [self pictureLocation: event]
	  button: ((([event modifierFlags] & NSEventModifierFlagControl) != 0) ? 1 : 0)];
}

- (void) rightMouseDown: (NSEvent *) event
{
  [picture press: [self pictureLocation: event] button: 2];
}

- (void) otherMouseDown: (NSEvent *) event
{
  [picture press: [self pictureLocation: event] button: 1];
}

@end

/* Commands */

static GraphicsWindow *
find (long n)
{
  return (pictures[@(n)]);
}

static void
place_window (NSWindow * window, long x, long y)
{
  static NSPoint cascade = { 0, 0 };
  NSRect screen = [[NSScreen mainScreen] visibleFrame];
  if ((x == DEFAULT_POSITION) || (y == DEFAULT_POSITION))
    {
      /* From the screen's top left, each window below and to the right
	 of the last.  (From the zero point AppKit leaves the first where
	 it is: at the bottom left, under the Dock.)  */
      if (NSEqualPoints (cascade, NSZeroPoint))
	cascade = (NSMakePoint ((NSMinX (screen)), (NSMaxY (screen))));
      cascade = [window cascadeTopLeftFromPoint: cascade];
      return;
    }
  NSRect frame = [window frame];
  CGFloat left = ((x >= 0) ? (screen.origin.x + x)
		  : (NSMaxX (screen) + x - frame.size.width));
  CGFloat top = ((y >= 0) ? (NSMaxY (screen) - y)
		 : (screen.origin.y - y + frame.size.height));
  [window setFrameTopLeftPoint: (NSMakePoint (left, top))];
}

static void
open_picture (long n, int width, int height, long x, long y, const char * title)
{
  GraphicsWindow * p = [[GraphicsWindow alloc] init];
  (p -> width) = width;
  (p -> height) = height;
  (p -> scale) = (new_picture_scale ());
  (p -> bitmap) = (make_bitmap (width, height, (p -> scale)));
  (p -> foreground) = 0x000000;
  (p -> background) = 0xFFFFFF;
  (p -> line_style) = 0;
  (p -> line_width) = 1;
  (p -> drawing_mode) = 3;
  (p -> presses) = [NSMutableArray array];
  [p fillBackground];
  pictures[@(n)] = p;
  if (hidden_mode)
    {
      (p -> hidden) = false;
      return;
    }
  NSPanel * w
    = [[NSPanel alloc]
	initWithContentRect: (NSMakeRect (0, 0, width, height))
		  styleMask: (NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
			      | NSWindowStyleMaskMiniaturizable
			      | NSWindowStyleMaskResizable
			      | NSWindowStyleMaskNonactivatingPanel)
		    backing: NSBackingStoreBuffered
		      defer: NO];
  [w setReleasedWhenClosed: NO];
  [w setHidesOnDeactivate: NO];
  [w setBecomesKeyOnlyIfNeeded: YES];
  [w setTitle: [NSString stringWithUTF8String: title]];
  [w setDelegate: p];
  GraphicsView * v = [[GraphicsView alloc] initWithFrame: (NSMakeRect (0, 0, width, height))];
  (v -> picture) = p;
  [w setContentView: v];
  /* The title bar's menu: copy or save the picture.  */
  NSMenu * menu = [[NSMenu alloc] init];
  [[menu addItemWithTitle: @"Copy Picture" action: @selector (copyPicture:)
	    keyEquivalent: @""] setTarget: p];
  [[menu addItemWithTitle: @"Save Picture As\u2026" action: @selector (savePictureAs:)
	    keyEquivalent: @""] setTarget: p];
  NSPopUpButton * button = [[NSPopUpButton alloc] initWithFrame: NSZeroRect pullsDown: YES];
  [button setBordered: NO];
  [[button cell] setArrowPosition: NSPopUpNoArrow];
  /* The button shows its first item: the icon, with no title (a bare
     NSMenuItem's title is "NSMenuItem").  */
  NSMenuItem * icon = [[NSMenuItem alloc] initWithTitle: @"" action: NULL keyEquivalent: @""];
  [icon setImage: [NSImage imageWithSystemSymbolName: @"square.and.arrow.down"
			    accessibilityDescription: @"Picture"]];
  [menu insertItem: icon atIndex: 0];
  [button setMenu: menu];
  [button sizeToFit];
  NSTitlebarAccessoryViewController * accessory
    = [[NSTitlebarAccessoryViewController alloc] init];
  [accessory setView: button];
  [accessory setLayoutAttribute: NSLayoutAttributeRight];
  [w addTitlebarAccessoryViewController: accessory];
  (p -> window) = w;
  (p -> view) = v;
  place_window (w, x, y);
  [p show];
}

static void
resize_picture (GraphicsWindow * p, int width, int height)
{
  [p remakeBitmap: width height: height scale: (p -> scale)];
  if ((p -> window) != nil)
    [(p -> window) setContentSize: (NSMakeSize (width, height))];
}

static void
draw_text (GraphicsWindow * p, double x, double y, const char * text)
{
  NSString * string = [NSString stringWithUTF8String: text];
  if (string == nil)
    return;
  static CTFontRef font;
  if (font == NULL)
    font = (CTFontCreateUIFontForLanguage (kCTFontUIFontSystem, 12, NULL));
  NSDictionary * attributes
    = @{ ((__bridge NSString *) kCTFontAttributeName): ((__bridge id) font),
	 ((__bridge NSString *) kCTForegroundColorFromContextAttributeName): @YES };
  NSAttributedString * a = [[NSAttributedString alloc] initWithString: string
							  attributes: attributes];
  CTLineRef line = (CTLineCreateWithAttributedString ((__bridge CFAttributedStringRef) a));
  CGContextSetTextPosition ((p -> bitmap), x, y);
  CTLineDraw (line, (p -> bitmap));
  CFRelease (line);
}

/* The text after the first COUNT fields of LINE.  */
static const char *
rest (const char * line, int count)
{
  while (count-- > 0)
    {
      while ((*line != '\0') && (*line != ' '))
	line += 1;
      if (*line == ' ')
	line += 1;
    }
  return (line);
}

/* Run one command; true if a window's picture changed.  */
static bool
run (const char * line)
{
  char name[16];
  long n = 0;
  long serial = 0;
  if (sscanf (line, "%15s %ld %ld", name, (&n), (&serial)) < 1)
    return (false);
  if (strcmp (name, "sync") == 0)
    {
      reply ("%ld ok", serial);
      return (false);
    }
  if (strcmp (name, "open") == 0)
    {
      int width, height;
      long x, y;
      if (sscanf (line, "%*s %*d %d %d %ld %ld", (&width), (&height), (&x), (&y)) == 4)
	open_picture (n, width, height, x, y, (rest (line, 6)));
      return (false);
    }
  GraphicsWindow * p = (find (n));
  if (p == nil)
    {
      /* Answer as for a hidden window, so that Scheme never waits.  */
      if ((strcmp (name, "save") == 0) || (strcmp (name, "copy") == 0))
	reply ("%ld error no such window", serial);
      else if (strcmp (name, "button") == 0)
	reply ("%ld closed", serial);
      return (false);
    }
  CGContextRef c = (p -> bitmap);
  double a, b, d, e;
  if (strcmp (name, "line") == 0)
    {
      if (sscanf (line, "%*s %*d %lf %lf %lf %lf", (&a), (&b), (&d), (&e)) != 4)
	return (false);
      [p setPen];
      if ((a == d) && (b == e))
	CGContextFillRect (c, (CGRectMake (a, b, (p -> line_width), (p -> line_width))));
      else
	{
	  /* From the middle of one end point's square (a point is the
	     pen's square with its top left there) to the other's, and
	     half a width on at each end: so the line covers both
	     squares, and along an axis, whole pixels, as does each
	     dash.  */
	  CGFloat o = (0.5 * (p -> line_width));
	  double length = (hypot ((d - a), (e - b)));
	  double ox = (o * (d - a) / length);
	  double oy = (o * (e - b) / length);
	  CGContextBeginPath (c);
	  CGContextMoveToPoint (c, (a + o - ox), (b + o - oy));
	  CGContextAddLineToPoint (c, (d + o + ox), (e + o + oy));
	  CGContextStrokePath (c);
	}
      return (true);
    }
  if (strcmp (name, "point") == 0)
    {
      if (sscanf (line, "%*s %*d %lf %lf", (&a), (&b)) != 2)
	return (false);
      [p setPen];
      CGContextFillRect (c, (CGRectMake (a, b, (p -> line_width), (p -> line_width))));
      return (true);
    }
  if (strcmp (name, "text") == 0)
    {
      if (sscanf (line, "%*s %*d %lf %lf", (&a), (&b)) != 2)
	return (false);
      [p setPen];
      draw_text (p, a, b, (rest (line, 4)));
      return (true);
    }
  if (strcmp (name, "fill") == 0)
    {
      const char * s = (rest (line, 2));
      char * end;
      int count = 0;
      CGContextBeginPath (c);
      for (;;)
	{
	  double x = (strtod (s, (&end)));
	  if (end == s)
	    break;
	  s = end;
	  double y = (strtod (s, (&end)));
	  if (end == s)
	    break;
	  s = end;
	  if (count++ == 0)
	    CGContextMoveToPoint (c, x, y);
	  else
	    CGContextAddLineToPoint (c, x, y);
	}
      if (count > 2)
	{
	  [p setPen];
	  CGContextClosePath (c);
	  CGContextFillPath (c);
	}
      CGContextBeginPath (c);
      return (true);
    }
  if (strcmp (name, "clear") == 0)
    {
      [p fillBackground];
      if (p -> hidden)
	[p show];
      return (true);
    }
  if (strcmp (name, "colors") == 0)
    {
      sscanf (line, "%*s %*d %ld %ld", (&(p -> foreground)), (&(p -> background)));
      return (false);
    }
  if (strcmp (name, "pen") == 0)
    {
      int style, mode;
      double width;
      if (sscanf (line, "%*s %*d %d %lf %d", (&style), (&width), (&mode)) == 3)
	{
	  (p -> line_style) = style;
	  (p -> line_width) = ((width < 1) ? 1 : width);
	  (p -> drawing_mode) = mode;
	}
      return (false);
    }
  if (strcmp (name, "clip") == 0)
    {
      if (sscanf (line, "%*s %*d %lf %lf %lf %lf", (&a), (&b), (&d), (&e)) == 4)
	{
	  (p -> clipped) = true;
	  (p -> clip) = (CGRectMake (a, b, (d - a + 1), (e - b + 1)));
	  [p applyClip];
	}
      return (false);
    }
  if (strcmp (name, "noclip") == 0)
    {
      (p -> clipped) = false;
      [p applyClip];
      return (false);
    }
  if (strcmp (name, "title") == 0)
    {
      if ((p -> window) != nil)
	[(p -> window) setTitle: [NSString stringWithUTF8String: (rest (line, 2))]];
      return (false);
    }
  if (strcmp (name, "move") == 0)
    {
      long x, y;
      if (((p -> window) != nil)
	  && (sscanf (line, "%*s %*d %ld %ld", (&x), (&y)) == 2))
	place_window ((p -> window), x, y);
      return (false);
    }
  if (strcmp (name, "resize") == 0)
    {
      int width, height;
      if ((sscanf (line, "%*s %*d %d %d", (&width), (&height)) == 2)
	  && (width > 0) && (height > 0))
	resize_picture (p, width, height);
      return (true);
    }
  if (strcmp (name, "save") == 0)
    {
      NSString * error = [p saveTo: [NSString stringWithUTF8String: (rest (line, 3))]];
      if (error == nil)
	reply ("%ld ok", serial);
      else
	reply ("%ld error %s", serial, [error UTF8String]);
      return (false);
    }
  if (strcmp (name, "copy") == 0)
    {
      [p copyPicture: nil];
      reply ("%ld ok", serial);
      return (false);
    }
  if (strcmp (name, "button") == 0)
    {
      if ([(p -> presses) count] > 0)
	{
	  NSArray * press = (p -> presses)[0];
	  [(p -> presses) removeObjectAtIndex: 0];
	  reply ("%ld %d %d %d", serial, [press[0] intValue], [press[1] intValue],
		 [press[2] intValue]);
	}
      else if (p -> hidden)
	reply ("%ld closed", serial);
      else
	reply ("%ld none", serial);
      return (false);
    }
  if (strcmp (name, "press") == 0)
    {
      double x, y;
      int button;
      if (sscanf (line, "%*s %*d %lf %lf %d", (&x), (&y), (&button)) == 3)
	[p press: (NSMakePoint (x, y)) button: button];
      return (false);
    }
  if (strcmp (name, "discard") == 0)
    {
      [(p -> presses) removeAllObjects];
      return (false);
    }
  if (strcmp (name, "close") == 0)
    {
      if ((p -> window) != nil)
	{
	  [(p -> window) setDelegate: nil];
	  [(p -> window) close];
	}
      CGContextRelease (p -> bitmap);
      [pictures removeObjectForKey: @(n)];
      return (false);
    }
  return (false);
}

/* The standard input, read on a thread of its own; each read's
   complete lines are run on the main thread, in order.  */
static void *
read_commands (void * ignore)
{
  (void) ignore;
  size_t size = 65536;
  size_t have = 0;
  char * buffer = (malloc (size));
  for (;;)
    {
      if (have == size)
	{
	  size *= 2;
	  buffer = (realloc (buffer, size));
	}
      ssize_t got = (read (STDIN_FILENO, (buffer + have), (size - have)));
      if (got <= 0)
	break;
      have += got;
      char * end = (buffer + have);
      while ((end > buffer) && (end[-1] != '\n'))
	end -= 1;
      if (end == buffer)
	continue;
      end -= 1;
      size_t length = ((end - buffer) + 1);
      NSData * lines = [NSData dataWithBytes: buffer length: length];
      memmove (buffer, (buffer + length), (have - length));
      have -= length;
      dispatch_async (dispatch_get_main_queue (), ^{
	  @autoreleasepool
	    {
	      NSMutableSet * changed = [NSMutableSet set];
	      const char * s = [lines bytes];
	      const char * limit = (s + [lines length]);
	      while (s < limit)
		{
		  const char * nl = (memchr (s, '\n', (limit - s)));
		  char * line = (strndup (s, (nl - s)));
		  long n = 0;
		  if (run (line) && (sscanf (line, "%*s %ld", (&n)) == 1))
		    {
		      GraphicsWindow * p = (find (n));
		      if (p != nil)
			[changed addObject: p];
		    }
		  free (line);
		  s = (nl + 1);
		}
	      for (GraphicsWindow * p in changed)
		[p refresh];
	    }
	});
    }
  dispatch_async (dispatch_get_main_queue (), ^{ exit (0); });
  return (NULL);
}

int
graphics_server_main (void)
{
  @autoreleasepool
    {
      pictures = [NSMutableDictionary dictionary];
      hidden_mode = ((getenv ("MITSCHEME_GRAPHICS_HIDDEN")) != NULL);
      pthread_t reader;
      if (hidden_mode)
	{
	  pthread_create ((&reader), NULL, read_commands, NULL);
	  dispatch_main ();
	}
      [NSApplication sharedApplication];
      [NSApp setActivationPolicy: NSApplicationActivationPolicyAccessory];
      pthread_create ((&reader), NULL, read_commands, NULL);
      [NSApp run];
    }
  return (0);
}
