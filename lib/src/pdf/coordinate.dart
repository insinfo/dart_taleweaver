/// Engine → PDF coordinate transform. The engine is y-down / top-left / CSS px
/// (1/96in); PDF user space is y-up / bottom-left / point (1/72in).
library;

const double pxToPt = 72 / 96; // 0.75

/// Engine point (x,y) in a page of physical height [pageHeightPx] → PDF (x, y) pt.
(double, double) pointYUp(double xPx, double yPx, double pageHeightPx) =>
    (xPx * pxToPt, (pageHeightPx - yPx) * pxToPt);

/// Engine top-left rect (x,y,w,h) → PDF `re` operands (x,y,w,h) pt, where the PDF
/// y is the rect's BOTTOM edge flipped against the page height.
(double, double, double, double) rectYUp(
  double xPx,
  double yPx,
  double wPx,
  double hPx,
  double pageHeightPx,
) =>
    (
      xPx * pxToPt,
      (pageHeightPx - yPx - hPx) * pxToPt,
      wPx * pxToPt,
      hPx * pxToPt,
    );

/// Physical page (widthPx, heightPx) → PDF MediaBox [0, 0, w, h] in points.
(double, double, double, double) mediaBoxOf(
  double widthPx,
  double heightPx,
) =>
    (0, 0, widthPx * pxToPt, heightPx * pxToPt);
