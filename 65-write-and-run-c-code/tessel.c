/*
 * Tessellation for Gate by Gate - port of the C64 version, which was a
 * port of "Tessellation for the Palm"
 * (c) 1998-2003 David Rasch, GPL v2 or later.
 *
 * UI:
 *
 *   +------------------------------------------------------+
 *   | TESSELLATION  V1.0                 C64 PORT          |
 *   +---------+---------------------------+----------------+
 *   | keys    |                           | figure info    |
 *   |         |          canvas           |                |
 *   |         |                           |                |
 *   +---------+---------------------------+----------------+
 *   | status bar                                            |
 *   | footer                                                |
 *   +------------------------------------------------------+
 *
 * Keys (edit mode):
 *   CRSR        move cursor 1 unit     I J K L  move cursor 4 units
 *   SPACE/RET   grab vertex under cursor, or break the line under the
 *               cursor (inserts a vertex) and grab it; press again to drop
 *   DEL         remove last selected vertex
 *   1 2 3       select figure: square, square90, triangle
 *   R           reset figure        F  fit/centre figure
 *   Q           quit
 *   any other key: show the tessellation (lines only);
 *   any key in the tessellation view returns to edit mode.
 */

#include <string.h>

/* keyboard routines in sys.s */
extern unsigned char getkey(void);
extern unsigned char kbhit(void);
extern void flush(void);
extern void restart(void);

#define KEY_RIGHT 0x80
#define KEY_LEFT  0x81
#define KEY_DOWN  0x82
#define KEY_UP    0x83

/* ---- display: bitmap at $A000, colors at $9C00, font in the ROM at $C000 ---- */
#define BITMAP  ((unsigned char *)0xA000)
#define COLORS  ((unsigned char *)0x9C00)
#define FONT    ((unsigned char *)0xC000)

#define W 320
#define H 200

/* ---- C64 colour names (screen byte high nibble = foreground) ---- */
#define C_BLACK   0
#define C_WHITE   1
#define C_RED     2
#define C_CYAN    3
#define C_PURPLE  4
#define C_GREEN   5
#define C_BLUE    6
#define C_YELLOW  7
#define C_ORANGE  8
#define C_BROWN   9
#define C_LRED    10
#define C_DGRAY   11
#define C_MGRAY   12
#define C_LGREEN  13
#define C_LBLUE   14
#define C_LGRAY   15

/* ---- UI layout in 40x25 character cells ---- */
#define SCRW 40
#define SCRH 25

#define TITLE_Y   0
#define STATUS_Y 23
#define FOOT_Y   24

#define L_X0  0
#define L_X1  6
#define C_X0  7
#define C_X1 32
#define R_X0 33
#define R_X1 39

#define TOP_Y  1
#define BOT_Y 22

/* canvas pixel rectangle */
#define CANVAS_X0 (C_X0 * 8)       /* 56  */
#define CANVAS_X1 (C_X1 * 8 + 7)   /* 263 */
#define CANVAS_Y0 (TOP_Y * 8)      /* 8   */
#define CANVAS_Y1 (BOT_Y * 8 + 7)  /* 183 */

/* ---- figure ---- */
#define NLINES 2
#define MAXV   40
#define FR     16          /* coordinates are fixed point, 1/16 unit */
#define EDSC_MAX 4         /* edit scale in half pixels per unit     */
#define EDSC_MIN 2
#define FITPAD 16          /* free room around the figure after fit (units) */
#define PS     2           /* hit margin in units (POINTSIZE)        */

typedef struct {
    const char *name;
    int p[NLINES][8];      /* x1,y1 -> x2,y2 (p1 chain), x3,y3 -> x4,y4 (p2) */
    int rot[NLINES];       /* rotation p1 -> p2 in degrees (multiple of 30) */
    int rotinc;            /* tessellation rotation step in degrees      */
    int gx, gy, shiftx;    /* tessellation grid (figure units)           */
    int cu, cv;            /* initial cursor                             */
} FigDef;

/* TFigureSquare(), TFigureSquare90(), TFigureTriangle() */
static const FigDef figs[3] = {
    { "square  ",
      { {0, 0, 0, 80, 80, 0, 80, 80}, {0, 0, 80, 0, 0, 80, 80, 80} },
      { 0, 0 }, 360, 80, 80, 0, 40, 40 },
    { "square90",
      { {0, 0, 0, 80, 0, 0, 80, 0}, {80, 80, 0, 80, 80, 80, 80, 0} },
      { -90, 90 }, 90, 160, 160, 0, 40, 40 },
    { "triangle",
      { {0, 0, -50, 87, 0, 0, 50, 87}, {0, 87, -50, 87, 0, 87, 50, 87} },
      { -60, 180 }, 60, 300, 87, 150, 0, 50 },
};
static const FigDef *fig = &figs[0];

static int EDX, EDY, UMIN, UMAX, VMIN, VMAX;
static unsigned char edsc = EDSC_MAX;   /* current edit scale, pixels*2 per unit */
static long lca[NLINES], lsa[NLINES];   /* line rotation, * 16384 */

/* sin(k*30 deg) * 16384 */
static const int sintab[12] = {
    0, 8192, 14189, 16384, 14189, 8192, 0, -8192, -14189, -16384, -14189, -8192
};

static void cossin(int deg, long *c, long *sn)
{
    unsigned char k;
    deg %= 360;
    if (deg < 0) deg += 360;
    k = deg / 30;
    *sn = sintab[k];
    *c = sintab[(k + 3) % 12];
}

static int  vx1[NLINES][MAXV], vy1[NLINES][MAXV];   /* points           */
static int  vx2[NLINES][MAXV], vy2[NLINES][MAXV];   /* corresponding pts*/
static unsigned char nv[NLINES];

static unsigned char grabbed;      /* a vertex is attached to the cursor */
static signed char selline = -1;   /* last selected line/vertex          */
static signed char selv = -1;
static unsigned char corrp;        /* grabbed on the corresponding point */

static int cu, cv;                 /* cursor in figure units             */

/* ---- graphics ---- */
static unsigned char *rowaddr[H];
static unsigned char pmode;        /* 0 set, 1 clear, 2 xor              */

/* line drawing in assembly (line.s) */
extern int lx0, ly0, lx1, ly1;
extern unsigned char lmode;
extern unsigned char rowlo[H], rowhi[H];
void aline(void);

static void line(int x0, int y0, int x1, int y1)
{
    lx0 = x0; ly0 = y0; lx1 = x1; ly1 = y1;
    lmode = pmode;
    aline();
}

/* floor(f / 2^n) for moderately sized signed values */
#define FLOOR3(f) ((int)((unsigned)((f) + 4096) >> 3) - 512)
#define FLOOR4(f) ((int)((unsigned)((f) + 4096) >> 4) - 256)
#define FLOOR5(f) ((int)((unsigned)((f) + 16384) >> 5) - 512)

static void clearbitmap(void)
{
    memset(BITMAP, 0, 8000);
}

static void gfx_on(void)
{
    unsigned char y;
    for (y = 0; y < H; ++y)
    {
        rowaddr[y] = BITMAP + (unsigned)y * 40;   /* linear: 40 bytes to a row */
        rowlo[y] = (unsigned)rowaddr[y] & 0xFF;
        rowhi[y] = (unsigned)rowaddr[y] >> 8;
    }
    clearbitmap();
    memset(COLORS, (C_WHITE << 4) | C_BLUE, 1000);
}

static void gfx_off(void)
{
    clearbitmap();
    memset(COLORS, (C_LBLUE << 4) | C_BLACK, 1000);
}

/* ---- character cell helpers ------------------------------------------ */

static void fillcells(unsigned char x0, unsigned char y0,
                      unsigned char x1, unsigned char y1,
                      unsigned char fg, unsigned char bg)
{
    unsigned char x, y;
    for (y = y0; y <= y1; ++y)
        for (x = x0; x <= x1; ++x)
            COLORS[y * SCRW + x] = (fg << 4) | bg;
}

static void clearcells(unsigned char x0, unsigned char y0,
                       unsigned char x1, unsigned char y1)
{
    unsigned char x, y, i, *p;
    /* linear bitmap: the 8 bytes of a cell are 40 apart, one on each row */
    for (y = y0; y <= y1; ++y)
        for (x = x0; x <= x1; ++x) {
            p = BITMAP + y * 320 + x;
            for (i = 0; i < 8; ++i, p += 40) *p = 0;
        }
}

static void text(unsigned char cx, unsigned char cy,
                 unsigned char fg, unsigned char bg, const char *s)
{
    unsigned char c, i, *p, *f;
    if (cy >= SCRH) return;
    while ((c = *s++) != 0) {
        if (cx >= SCRW) break;
        COLORS[cy * SCRW + cx] = (fg << 4) | bg;
        p = BITMAP + cy * 320 + cx;  /* the cell's top byte; the rest are 40 apart */
        if (c >= 32 && c < 127) {
            f = FONT + (c - 32) * 8;     /* the monitor's font, in the ROM */
            for (i = 0; i < 8; ++i, p += 40) *p = f[i];
        } else {
            for (i = 0; i < 8; ++i, p += 40) *p = 0;
        }
        ++cx;
    }
}

/* unsigned/signed decimal into buf; max 5 digits plus sign */
static void numstr(int v, char *buf)
{
    char tmp[6];
    unsigned char n = 0, i;
    unsigned int u;

    if (v < 0) { *buf++ = '-'; u = (unsigned int)(-v); }
    else u = (unsigned int)v;

    if (u == 0) { buf[0] = '0'; buf[1] = 0; return; }

    while (u && n < 5) { tmp[n++] = '0' + (u % 10); u /= 10; }
    for (i = 0; i < n; ++i) buf[i] = tmp[n - 1 - i];
    buf[n] = 0;
}

/* write a number padded with spaces to a fixed width */
static void numfield(unsigned char cx, unsigned char cy,
                     unsigned char fg, unsigned char bg,
                     int v, unsigned char width)
{
    char b[10];
    unsigned char n, i;

    numstr(v, b);
    n = 0;
    while (b[n]) ++n;
    if (n < width) {
        for (i = n; i < width; ++i) b[i] = ' ';
        b[width] = 0;
    }
    text(cx, cy, fg, bg, b);
}

/* ---- figure handling ------------------------------------------------ */

/* fixed point figure coordinate -> pixel offset at the current edit scale */
static int escale(int f)
{
    return (int)(((unsigned)(f + 4096) * edsc) >> 5) - ((int)edsc << 7);
}

static int floordiv(int a, int b)       /* b > 0 */
{
    int q = a / b;
    if (a % b < 0) --q;
    return q;
}

static void fitfigure(void)
{
    unsigned char l, i;
    int minx = 32767, miny = 32767, maxx = -32768, maxy = -32768;
    int cx, cy;

    for (l = 0; l < NLINES; ++l) {
        for (i = 0; i < nv[l]; ++i) {
            if (vx1[l][i] < minx) minx = vx1[l][i];
            if (vx1[l][i] > maxx) maxx = vx1[l][i];
            if (vy1[l][i] < miny) miny = vy1[l][i];
            if (vy1[l][i] > maxy) maxy = vy1[l][i];
            if (vx2[l][i] < minx) minx = vx2[l][i];
            if (vx2[l][i] > maxx) maxx = vx2[l][i];
            if (vy2[l][i] < miny) miny = vy2[l][i];
            if (vy2[l][i] > maxy) maxy = vy2[l][i];
        }
    }
    if (maxx < minx) { minx = maxx = 0; miny = maxy = 0; }

    cx = (minx + maxx) / 2;
    cy = (miny + maxy) / 2;

    /* largest scale that leaves FITPAD units of room on every side */
    for (edsc = EDSC_MAX; edsc > EDSC_MIN; --edsc) {
        if (((maxx - minx) / FR + 2 * FITPAD) * edsc <= 2 * (CANVAS_X1 - CANVAS_X0) &&
            ((maxy - miny) / FR + 2 * FITPAD) * edsc <= 2 * (CANVAS_Y1 - CANVAS_Y0))
            break;
    }

    EDX = (CANVAS_X0 + CANVAS_X1) / 2 - escale(cx);
    EDY = (CANVAS_Y0 + CANVAS_Y1) / 2 - escale(cy);

    UMIN = -floordiv((EDX - CANVAS_X0) * 2, edsc);
    UMAX = floordiv((CANVAS_X1 - EDX) * 2, edsc);
    VMIN = -floordiv((EDY - CANVAS_Y0) * 2, edsc);
    VMAX = floordiv((CANVAS_Y1 - EDY) * 2, edsc);

    if (cu < UMIN) cu = UMIN;
    if (cu > UMAX) cu = UMAX;
    if (cv < VMIN) cv = VMIN;
    if (cv > VMAX) cv = VMAX;
}

static void resetfigure(void)
{
    unsigned char l;
    const int *p;

    for (l = 0; l < NLINES; ++l) {
        p = fig->p[l];
        nv[l] = 2;
        vx1[l][0] = p[0] * FR; vy1[l][0] = p[1] * FR;
        vx1[l][1] = p[2] * FR; vy1[l][1] = p[3] * FR;
        vx2[l][0] = p[4] * FR; vy2[l][0] = p[5] * FR;
        vx2[l][1] = p[6] * FR; vy2[l][1] = p[7] * FR;
        cossin(fig->rot[l], &lca[l], &lsa[l]);
    }

    grabbed = 0;
    selline = selv = -1;
    cu = fig->cu; cv = fig->cv;
    fitfigure();
}

/* recompute the dependent point of vertex i on line l from the moved one:
   p2 = root2 + R (p1 - root1)   or   p1 = root1 + R^-1 (p2 - root2) */
static void syncvertex(unsigned char l, unsigned char i, unsigned char fromp2)
{
    long dx, dy, c = lca[l], sn = lsa[l];
    if (!fromp2) {
        dx = vx1[l][i] - vx1[l][0]; dy = vy1[l][i] - vy1[l][0];
        vx2[l][i] = vx2[l][0] + (int)((dx * c - dy * sn + 8192) >> 14);
        vy2[l][i] = vy2[l][0] + (int)((dx * sn + dy * c + 8192) >> 14);
    } else {
        dx = vx2[l][i] - vx2[l][0]; dy = vy2[l][i] - vy2[l][0];
        vx1[l][i] = vx1[l][0] + (int)((dx * c + dy * sn + 8192) >> 14);
        vy1[l][i] = vy1[l][0] + (int)((-dx * sn + dy * c + 8192) >> 14);
    }
}

/* fixed point figure coords -> edit pixels; cursor uses CX/CY */
#define EX(u) (EDX + escale(u))
#define EY(v) (EDY + escale(v))
#define CX(u) (EDX + escale((u) * FR))
#define CY(v) (EDY + escale((v) * FR))

/* clipped horizontal / vertical helper lines for canvas-only drawing */
static void hdot(int x0, int x1, int y)
{
    if (y < CANVAS_Y0 || y > CANVAS_Y1) return;
    if (x0 < CANVAS_X0) x0 = CANVAS_X0;
    if (x1 > CANVAS_X1) x1 = CANVAS_X1;
    if (x0 <= x1) line(x0, y, x1, y);
}

static void vdot(int y0, int y1, int x)
{
    if (x < CANVAS_X0 || x > CANVAS_X1) return;
    if (y0 < CANVAS_Y0) y0 = CANVAS_Y0;
    if (y1 > CANVAS_Y1) y1 = CANVAS_Y1;
    if (y0 <= y1) line(x, y0, x, y1);
}

static void marker(int u, int v, unsigned char filled)
{
    int x = EX(u), y = EY(v), i;
    if (filled) {
        for (i = -PS; i <= PS; ++i) hdot(x - PS, x + PS, y + i);
    } else {
        hdot(x - PS, x + PS, y - PS);
        hdot(x - PS, x + PS, y + PS);
        vdot(y - PS, y + PS, x - PS);
        vdot(y - PS, y + PS, x + PS);
    }
}

/* is segment j of line l attached to the grabbed vertex? */
static unsigned char issel(unsigned char l, unsigned char j)
{
    return grabbed && l == selline && (j == selv || j + 1 == selv);
}

/* TFigureDraw(): both chains of every line plus vertex markers.
   While a vertex is grabbed its segments are drawn with drawsel() (xor). */
static void drawfigure(void)
{
    unsigned char l, i, sel;
    for (l = 0; l < NLINES; ++l) {
        for (i = 0; i < nv[l]; ++i) {
            sel = (l == selline && i == selv);
            if (!(sel && grabbed)) {
                marker(vx1[l][i], vy1[l][i], sel);
                marker(vx2[l][i], vy2[l][i], sel);
            }
            if (i + 1 < nv[l] && !issel(l, i)) {
                line(EX(vx1[l][i]), EY(vy1[l][i]),
                     EX(vx1[l][i + 1]), EY(vy1[l][i + 1]));
                line(EX(vx2[l][i]), EY(vy2[l][i]),
                     EX(vx2[l][i + 1]), EY(vy2[l][i + 1]));
            }
        }
    }
}

/* xor the segments touching the grabbed vertex, plus its markers */
static void drawsel(void)
{
    unsigned char l = selline, i = selv, j;
    pmode = 2;
    for (j = (i ? i - 1 : 0); j <= i && j + 1 < nv[l]; ++j) {
        line(EX(vx1[l][j]), EY(vy1[l][j]), EX(vx1[l][j + 1]), EY(vy1[l][j + 1]));
        line(EX(vx2[l][j]), EY(vy2[l][j]), EX(vx2[l][j + 1]), EY(vy2[l][j + 1]));
    }
    marker(vx1[l][i], vy1[l][i], 1);
    marker(vx2[l][i], vy2[l][i], 1);
    pmode = 0;
}

static void drawcursor(void)       /* always xor, clipped to canvas */
{
    int x = CX(cu), y = CY(cv);
    unsigned char old = pmode;
    pmode = 2;
    hdot(x - 6, x - 3, y);
    hdot(x + 3, x + 6, y);
    vdot(y - 6, y - 3, x);
    vdot(y + 3, y + 6, x);
    pmode = old;
}

/* ---- C64 UI --------------------------------------------------------- */

static const char *shortfig(void)
{
    switch (fig - figs) {
    case 0: return "square";
    case 1: return "sq90";
    default: return "tri";
    }
}

static unsigned int totalverts(void)
{
    unsigned char l;
    unsigned int n = 0;
    for (l = 0; l < NLINES; ++l) n += nv[l];
    return n;
}

static void drawtitle(void)
{
    fillcells(0, TITLE_Y, SCRW - 1, TITLE_Y, C_WHITE, C_BLUE);
    text(1, TITLE_Y, C_WHITE, C_BLUE, "tessellation");
    text(14, TITLE_Y, C_LGRAY, C_BLUE, "v1.0");
    text(28, TITLE_Y, C_LGRAY, C_BLUE, "gate by gate");
}

static void drawpanel_l(void)
{
    text(1, 1, C_YELLOW, C_BLACK, "crsr");
    text(1, 2, C_LBLUE, C_BLACK, "move");
    text(1, 3, C_YELLOW, C_BLACK, "ijkl");
    text(1, 4, C_LBLUE, C_BLACK, "fast");
    text(1, 5, C_YELLOW, C_BLACK, "space");
    text(1, 6, C_LBLUE, C_BLACK, "grab");
    text(1, 7, C_LBLUE, C_BLACK, "break");
    text(1, 8, C_LBLUE, C_BLACK, "drop");
    text(1, 9, C_YELLOW, C_BLACK, "del");
    text(1, 10, C_LBLUE, C_BLACK, "rmv");
    text(1, 11, C_YELLOW, C_BLACK, "1-3");
    text(1, 12, C_LBLUE, C_BLACK, "fig");
    text(1, 13, C_YELLOW, C_BLACK, "r");
    text(1, 14, C_LBLUE, C_BLACK, "reset");
    text(1, 15, C_YELLOW, C_BLACK, "f");
    text(1, 16, C_LBLUE, C_BLACK, "fit");
    text(1, 17, C_YELLOW, C_BLACK, "q");
    text(1, 18, C_LBLUE, C_BLACK, "quit");
    text(1, 19, C_YELLOW, C_BLACK, "any");
    text(1, 20, C_LBLUE, C_BLACK, "key");
    text(1, 21, C_LBLUE, C_BLACK, "tile");
}

static void drawcoords(void)
{
    text(34, 15, C_LBLUE, C_BLACK, "x");
    numfield(35, 15, C_WHITE, C_BLACK, cu, 4);
    text(34, 16, C_LBLUE, C_BLACK, "y");
    numfield(35, 16, C_WHITE, C_BLACK, cv, 4);
}

static void drawpanel_r(void)
{
    text(34, 1, C_YELLOW, C_BLACK, "figure");
    text(34, 2, C_WHITE, C_BLACK, shortfig());

    text(34, 4, C_YELLOW, C_BLACK, "rot");
    numfield(34, 5, C_WHITE, C_BLACK, fig->rotinc, 3);

    text(34, 7, C_YELLOW, C_BLACK, "grid");
    text(34, 8, C_LBLUE, C_BLACK, "x");
    numfield(35, 8, C_WHITE, C_BLACK, fig->gx, 3);
    text(34, 9, C_LBLUE, C_BLACK, "y");
    numfield(35, 9, C_WHITE, C_BLACK, fig->gy, 3);

    text(34, 11, C_YELLOW, C_BLACK, "mode");
    text(34, 12, grabbed ? C_LGREEN : C_LGRAY, C_BLACK,
         grabbed ? "grab" : "free");

    text(34, 14, C_YELLOW, C_BLACK, "curs");
    drawcoords();

    text(34, 18, C_YELLOW, C_BLACK, "verts");
    numfield(34, 19, C_WHITE, C_BLACK, (int)totalverts(), 2);
}

static void drawstatus(void)
{
    fillcells(0, STATUS_Y, SCRW - 1, STATUS_Y, C_WHITE, C_BLUE);
    if (grabbed) {
        text(1, STATUS_Y, C_LGREEN, C_BLUE, "grab");
        text(7, STATUS_Y, C_WHITE, C_BLUE, "space:drop  del:rmv  any:tile");
    } else {
        text(1, STATUS_Y, C_LGRAY, C_BLUE, "free");
        text(7, STATUS_Y, C_WHITE, C_BLUE, "space:grab  del:rmv  any:tile");
    }
}

static void drawfooter(void)
{
    fillcells(0, FOOT_Y, SCRW - 1, FOOT_Y, C_LGRAY, C_BLACK);
    text(1, FOOT_Y, C_LGRAY, C_BLACK, "gpl v2  (c) d. rasch 1998-2003");
    text(34, FOOT_Y, C_LBLUE, C_BLACK, "6502");
}

static void paintchrome(void)
{
    drawtitle();

    fillcells(L_X0, TOP_Y, L_X1, BOT_Y, C_LBLUE, C_BLACK);
    fillcells(R_X0, TOP_Y, R_X1, BOT_Y, C_LBLUE, C_BLACK);
    fillcells(C_X0, TOP_Y, C_X1, BOT_Y, C_BLUE, C_LGRAY);

    drawpanel_l();
    drawpanel_r();
    drawstatus();
    drawfooter();

    pmode = 0;

    /* vertical panel separators: light blue on black side panels */
    line(55, CANVAS_Y0, 55, CANVAS_Y1);
    line(264, CANVAS_Y0, 264, CANVAS_Y1);

    /* canvas frame: blue on the light-gray canvas */
    line(CANVAS_X0, CANVAS_Y0, CANVAS_X1, CANVAS_Y0);
    line(CANVAS_X0, CANVAS_Y1, CANVAS_X1, CANVAS_Y1);

    /* title underline: white on blue */
    line(0, 7, W - 1, 7);
}

static void editscreen(void)
{
    clearbitmap();
    paintchrome();
    pmode = 0;
    drawfigure();
    if (grabbed) drawsel();
    drawcursor();
}

/* is point (px,py) within PS of segment a-b (all in fixed point)? */
static unsigned char nearseg(int px, int py, int ax, int ay, int bx, int by)
{
    long dx = FLOOR4(bx) - FLOOR4(ax), dy = FLOOR4(by) - FLOOR4(ay);
    long wx = (px - ax) / FR, wy = (py - ay) / FR;
    long len2 = dx * dx + dy * dy;
    long dot = wx * dx + wy * dy;
    long cr = wx * dy - wy * dx;
    if (len2 == 0) return 0;
    if (dot <= 0 || dot >= len2) return 0;               /* inside segment */
    if (cr * cr > (long)PS * PS * len2) return 0;        /* |dist| <= PS   */
    return 1;
}

static unsigned char hitpoint(int x, int y)
{
    int u = cu * FR, v = cv * FR;
    return u >= x - PS * FR && u <= x + PS * FR &&
           v >= y - PS * FR && v <= y + PS * FR;
}

/* TFigureMouseDown(): TLineHit() first, then TLineBreakAtXY() */
static unsigned char grab(void)
{
    unsigned char l, i, k;
    int pu = cu * FR, pv = cv * FR;

    for (l = 0; l < NLINES; ++l) {
        /* TLineHit: not the root, not the last vertex */
        for (i = 1; i + 1 < nv[l]; ++i) {
            if (hitpoint(vx1[l][i], vy1[l][i])) { corrp = 0; goto found; }
            if (hitpoint(vx2[l][i], vy2[l][i])) { corrp = 1; goto found; }
        }
        /* TLineBreakAtXY: new vertex at the cursor position */
        if (nv[l] >= MAXV) continue;
        for (i = 0; i + 1 < nv[l]; ++i) {
            if (nearseg(pu, pv, vx1[l][i], vy1[l][i],
                        vx1[l][i + 1], vy1[l][i + 1]))
                corrp = 0;
            else if (nearseg(pu, pv, vx2[l][i], vy2[l][i],
                             vx2[l][i + 1], vy2[l][i + 1]))
                corrp = 1;
            else
                continue;
            for (k = nv[l]; k > i + 1; --k) {       /* insert behind i */
                vx1[l][k] = vx1[l][k - 1]; vy1[l][k] = vy1[l][k - 1];
                vx2[l][k] = vx2[l][k - 1]; vy2[l][k] = vy2[l][k - 1];
            }
            ++nv[l];
            ++i;
            if (!corrp) { vx1[l][i] = pu; vy1[l][i] = pv; }
            else        { vx2[l][i] = pu; vy2[l][i] = pv; }
            syncvertex(l, i, corrp);
            goto found;
        }
    }
    return 0;
found:
    selline = l;
    selv = i;
    if (corrp) { cu = FLOOR4(vx2[l][i] + 8); cv = FLOOR4(vy2[l][i] + 8); }
    else       { cu = FLOOR4(vx1[l][i] + 8); cv = FLOOR4(vy1[l][i] + 8); }
    return 1;
}

/* TFigureRemovePoint() */
static unsigned char removepoint(void)
{
    unsigned char l = selline, k;
    if (selline < 0 || selv <= 0 || selv + 1 >= nv[l]) return 0;
    for (k = selv; k + 1 < nv[l]; ++k) {
        vx1[l][k] = vx1[l][k + 1]; vy1[l][k] = vy1[l][k + 1];
        vx2[l][k] = vx2[l][k + 1]; vy2[l][k] = vy2[l][k + 1];
    }
    --nv[l];
    selline = selv = -1;
    grabbed = 0;
    return 1;
}

static int clampi(int a, int lo, int hi)
{
    return a < lo ? lo : (a > hi ? hi : a);
}

/* move cursor (and grabbed vertex) by du,dv: TFigureMouseDrag() */
static void movecursor(int du, int dv)
{
    int nu = clampi(cu + du, UMIN, UMAX);
    int nvv = clampi(cv + dv, VMIN, VMAX);
    du = nu - cu; dv = nvv - cv;
    if (!du && !dv) return;

    drawcursor();                       /* remove cursor */
    if (grabbed) {
        unsigned char l = selline, i = selv;
        int ox1 = vx1[l][i], oy1 = vy1[l][i], ox2 = vx2[l][i], oy2 = vy2[l][i];
        int ou, ov;
        if (!corrp) { vx1[l][i] = nu * FR; vy1[l][i] = nvv * FR; }
        else        { vx2[l][i] = nu * FR; vy2[l][i] = nvv * FR; }
        syncvertex(l, i, corrp);
        /* the corresponding point must stay on screen too */
        ou = FLOOR4(corrp ? vx1[l][i] : vx2[l][i]);
        ov = FLOOR4(corrp ? vy1[l][i] : vy2[l][i]);
        vx1[l][i] = ox1; vy1[l][i] = oy1; vx2[l][i] = ox2; vy2[l][i] = oy2;
        if (ou < UMIN || ou > UMAX || ov < VMIN || ov > VMAX) {
            drawcursor();
            return;
        }
        drawsel();                      /* xor away old segments */
        if (!corrp) { vx1[l][i] = nu * FR; vy1[l][i] = nvv * FR; }
        else        { vx2[l][i] = nu * FR; vy2[l][i] = nvv * FR; }
        syncvertex(l, i, corrp);
        drawsel();
    }
    cu = nu; cv = nvv;
    drawcursor();
    drawcoords();
}

/* ---- tessellation --------------------------------------------------- */

/* tessellation scale: SC/16 pixel per figure unit (0.5) */
#define SC 8

static long rxs[NLINES][MAXV], rys[NLINES][MAXV];  /* rotated p1 * sc   */
static int px[NLINES][MAXV], py[NLINES][MAXV];     /* screen pixels     */

/* TFigureTesselate()/TLineTesselate(): draw the p1 chains of every line,
   rotated by 0, rotinc, 2*rotinc ... around the origin, on a grid.
   Positions are kept in 1/256 pixel (fixed point * sc) so all tiles
   round identically and join without gaps.
   Returns 1 if aborted by a keypress, else 0. */
static unsigned char tessellate(void)
{
    long c, sn, x0s, y0s, gxs;
    int rot, minx, maxx, miny, maxy, x0, y0, base, t, rx, ry;
    int r, rmin, rmax, cmin, wu, hu;
    unsigned char l, i, sc = SC;

    clearbitmap();
    memset(COLORS, (C_LBLUE << 4) | C_BLACK, 1000);   /* blue on black */
    pmode = 0;
    wu = W * 16 / sc + 1;                     /* screen size in units */
    hu = H * 16 / sc + 1;
    gxs = (long)fig->gx * FR * sc;

    for (rot = 0; rot < 360; rot += fig->rotinc) {
        cossin(rot, &c, &sn);
        minx = miny = 32767; maxx = maxy = -32767;
        for (l = 0; l < NLINES; ++l)
            for (i = 0; i < nv[l]; ++i) {
                rx = (int)(((long)vx1[l][i] * c - (long)vy1[l][i] * sn + 8192) >> 14);
                ry = (int)(((long)vx1[l][i] * sn + (long)vy1[l][i] * c + 8192) >> 14);
                rxs[l][i] = (long)rx * sc + 128;
                rys[l][i] = (long)ry * sc + 128;
                t = FLOOR4(rx);
                if (t < minx) minx = t;
                if (t > maxx) maxx = t;
                t = FLOOR4(ry);
                if (t < miny) miny = t;
                if (t > maxy) maxy = t;
            }
        --minx; --miny; ++maxx; ++maxy;

        /* rows: y0 = r*gy must satisfy y0+maxy >= 0 and y0+miny <= hu */
        rmin = -((maxy + fig->gy - 1) / fig->gy);
        if (maxy < 0) rmin = (-maxy + fig->gy - 1) / fig->gy;
        rmax = (hu - miny) / fig->gy;
        for (r = rmin; r <= rmax; ++r) {
            if (kbhit()) return 1;              /* allow abort */
            y0 = r * fig->gy;
            y0s = (long)y0 * FR * sc;
            /* row shift, reduced modulo gx */
            base = (int)(((long)r * fig->shiftx) % fig->gx);
            /* first column with x0+maxx >= 0 */
            cmin = 0;
            while (base + cmin * fig->gx + maxx >= 0) --cmin;
            ++cmin;
            while (base + cmin * fig->gx + maxx < 0) ++cmin;
            x0 = base + cmin * fig->gx;
            x0s = (long)x0 * FR * sc;
            for (; x0 + minx <= wu; x0 += fig->gx, x0s += gxs) {
                for (l = 0; l < NLINES; ++l)
                    for (i = 0; i < nv[l]; ++i) {
                        px[l][i] = (int)((rxs[l][i] + x0s) >> 8);
                        py[l][i] = (int)((rys[l][i] + y0s) >> 8);
                    }
                for (l = 0; l < NLINES; ++l)
                    for (i = 0; i + 1 < nv[l]; ++i)
                        line(px[l][i], py[l][i], px[l][i + 1], py[l][i + 1]);
            }
        }
    }
    return 0;
}

static void tessview(void)
{
    fillcells(0, STATUS_Y, SCRW - 1, STATUS_Y, C_WHITE, C_BLACK);
    clearcells(0, STATUS_Y, SCRW - 1, STATUS_Y);
    fillcells(0, FOOT_Y, SCRW - 1, FOOT_Y, C_LBLUE, C_BLACK);
    clearcells(0, FOOT_Y, SCRW - 1, FOOT_Y);

    text(1, STATUS_Y, C_WHITE, C_BLACK, "tessellation");
    text(1, FOOT_Y, C_LBLUE, C_BLACK, fig->name);
    text(28, FOOT_Y, C_YELLOW, C_BLACK, "any key");
}

/* ---- main ----------------------------------------------------------- */

int main(void)
{
    unsigned char k, run = 1;

    gfx_on();
    resetfigure();
    editscreen();

    while (run) {
        k = getkey();
        switch (k) {
        case KEY_LEFT:  movecursor(-1, 0); break;
        case KEY_RIGHT: movecursor(1, 0);  break;
        case KEY_UP:    movecursor(0, -1); break;
        case KEY_DOWN:  movecursor(0, 1);  break;
        case 'j': movecursor(-4, 0); break;
        case 'l': movecursor(4, 0);  break;
        case 'i': movecursor(0, -4); break;
        case 'k': movecursor(0, 4);  break;
        case ' ':
        case 13:
            if (grabbed) {
                grabbed = 0;            /* TFigureMouseUp() */
                editscreen();           /* full clean redraw */
            } else if (grab()) {
                grabbed = 1;
                editscreen();
            }
            break;
        case 127:
            if (removepoint()) editscreen();
            break;
        case '1':
        case '2':
        case '3':
            fig = &figs[k - '1'];
            /* fall through */
        case 'r':
            resetfigure();
            editscreen();
            break;
        case 'f':
            fitfigure();
            editscreen();
            break;
        case 'q':
        case 27:
            run = 0;
            break;
        default:                        /* any other key: tessellate */
            if (!tessellate()) {
                tessview();
                getkey();
            }
            flush();
            editscreen();
            break;
        }
    }
    gfx_off();
    restart();                          /* back to the monitor, from the reset vector */
    return 0;
}
