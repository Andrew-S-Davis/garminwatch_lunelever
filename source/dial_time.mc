using Toybox.Graphics as Gfx;
using Toybox.Math as Math;
using Toybox.System as Sys;
using Toybox.Time as Time;
using Toybox.SensorHistory as SH;
using Toybox.WatchUi  as Ui;
using Toybox.Time.Gregorian as Gregorian;
using Toybox.ActivityMonitor as AM;

module SimpleDials {
    module SimpleDials {

        // Pool: resId -> { :bmp => Ui.BitmapResource, :refs => Long }
        var _pool = {};

        // Acquire a WatchUi.BitmapResource (type matches Ui.loadResource)
        function acquireBitmap(resId) as Ui.BitmapResource? {
            var rec = _pool[resId];
            if (rec == null) {
                var bmp = Ui.loadResource(resId) as Ui.BitmapResource?;
                if (bmp == null) { return null; }
                _pool[resId] = { :bmp => bmp, :refs => 1l };
                return bmp;
            }
            rec[:refs] = (rec[:refs] + 1).toLong();
            return rec[:bmp] as Ui.BitmapResource?;
        }

        function releaseBitmap(resId) as Void {
            var rec = _pool[resId];
            if (rec == null) { return; }
            var n = (rec[:refs] - 1).toLong();
            if (n <= 0l) {
                _pool.remove(resId); // drop final ref; GC reclaims
            } else {
                rec[:refs] = n;
            }
        }

        function purgeAll() as Void {
            _pool = {};
        }

        // Kept for convenience elsewhere
        function ensureTransform(existing as Gfx.AffineTransform?) as Gfx.AffineTransform {
            return (existing == null) ? new Gfx.AffineTransform() : existing;
        }
    }

    
    // ================================
    // Steps Dial
    class StepsSubdial {
        private var _cx, _cy;
        private var _sizePx = null;
        private var _bitmapResId;
        private var _bitmap = null;
        private var _bufferedBitmap = null;
        private var _isVisible = true;
        
        // Cache computed values
        private var _lastAngleRad = 0.0;
        private var _lastStepCount = -1;
        
        // Constants
        private const STEPS_PER_ROTATION = 1000;
        private const DEGREES_PER_1K = 21.5;
        private const RAD_PER_1K = 0.3752458; // Pre-computed: 15° in radians
        
        function initialize(cx, cy) {
            _cx = cx;
            _cy = cy;
            _bitmapResId = Rez.Drawables.steps_dial;
        }

        function updateData() {
            var info = ActivityMonitor.getInfo();
            var steps = (info != null && info.steps != null) ? info.steps : 0;


            if (steps != _lastStepCount) {
            _lastStepCount = steps;
            _lastAngleRad = (steps.toFloat() / STEPS_PER_ROTATION) * RAD_PER_1K;
            }
            }
        
        function onLayout(dc) {
            if (_bitmap != null) { return; } // Already loaded
            
            try {
                _bitmap = SimpleDials.acquireBitmap(_bitmapResId); // Use shared cache
                
                // Only create BufferedBitmap if transforms are supported
                if (Gfx has :AffineTransform && Gfx has :BufferedBitmap) {
                    var bw = _bitmap.getWidth();
                    var bh = _bitmap.getHeight();
                    
                    var bbRef = Gfx.createBufferedBitmap({
                        :width => bw,
                        :height => bh,
                        :alphaBlending => Gfx.ALPHA_BLENDING_FULL
                    });
                    _bufferedBitmap = bbRef.get();
                    _bufferedBitmap.getDc().drawBitmap(0, 0, _bitmap);
                }
            } catch (ex) {
                // Fallback: simple bitmap only
                if (_bitmap == null) {
                    _bitmap = Ui.loadResource(_bitmapResId);
                }
            }
        }
        
        function draw(dc) {
            if (!_isVisible || _bitmap == null) { return; }
            
            // Get steps (cache ActivityInfo if polling frequently)
            var info = ActivityMonitor.getInfo();
            var steps = (info != null && info.steps != null) ? info.steps : 0;
            
            // Only recompute if changed
            if (steps != _lastStepCount) {
                _lastStepCount = steps;
                // Use pre-computed constant
                _lastAngleRad = (steps.toFloat() / STEPS_PER_ROTATION) * RAD_PER_1K;
            }
            
            // Draw with or without transform
            if (_bufferedBitmap != null) {
            _drawTransformed(dc);
            } else {
            _drawSimple(dc);
            }
        }
        
        private function _drawTransformed(dc) {
            var bw = _bufferedBitmap.getWidth();
            var scale = (_sizePx != null) ? (_sizePx.toFloat() / bw) : 1.0;
            
            var t = new Gfx.AffineTransform();
            t.translate(_cx, _cy);
            t.rotate(_lastAngleRad);
            if (scale != 1.0) { t.scale(scale, scale); }
            t.translate(-bw / 2.0, -_bufferedBitmap.getHeight() / 2.0);
            
            dc.drawBitmap2(0, 0, _bufferedBitmap, {
                :transform => t,
                :filterMode => Gfx.FILTER_MODE_BILINEAR
            });
        }
        
        private function _drawSimple(dc) {
            var bw = _bitmap.getWidth();
            dc.drawBitmap(_cx - bw / 2, _cy - _bitmap.getHeight() / 2, _bitmap);
        }
        
        function cleanup() {
            _bufferedBitmap = null;
            // Don't null _bitmap if using shared cache
            // _bitmap = null;
        }
    }

    // ================================
    // HandsDial270
    class HandsDial {
        // Position
        var cx; var cy;

        // ===== Dimensions =====
        // Lengths (center → apex tip)
        private var _hourLen = 100;
        private var _minLen  = 180;
        private var _secLen  = 180;

        // Rectangular body widths
        private var _hourW = 20;
        private var _minW  = 20;
        private var _secW  = 10;

        // Triangular tip (added onto the rectangular body)
        private var _hourTipLen = 10;   // triangle depth
        private var _minTipLen  = 10;   // triangle depth
        private var _tipApexW   = 2;    // width at apex (keep small to look sharp)

        // Overlap behind hub
        private var _hourTail = 8;
        private var _minTail  = 8;
        private var _secTail  = 10;

        // ===== Colors =====
        private var _handColor     = 0x000000;  // hour/minute
        private var _lumeColor     = 0xF1E9D2;  // default #f1e9d2
        private var _secColor      = 0xD03030;  // seconds
        private var _outlineColor  = 0xF1E9D2;

        // Seconds Mercedes roundel
        private var _secRoundelRadius = 7;
        private var _secRoundelInset  = 20;     // distance back from the seconds tip
        private var _secTriStarLen    = 6;

        // Features
        private var _showSeconds = true;
        private var _showShadow  = true;

        // Lume inside the rectangular body only
        private var _lumeWidthFrac = 0.3;  // fraction of body width
        private var _lumeLenFrac   = 0.75;  // fraction of body length (to neck)
        private var _lumeTipGapPx  = 6;     // gap before neck (no lume in triangle)

        // Cached angles
        private var _lastSec = -1;
        private var _angles = null; // [:hour, :min, :sec]

        // Buffers
        private var _polyBody4 = new [4];   // rectangle body
        private var _polyTip3  = new [3];   // triangle tip
        private var _lume4     = new [4];   // lume rectangle
        private var _sec4      = new [4];   // seconds shaft

        // Const
        private const TWO_PI  = 6.28318530718;
        private const HALF_PI = 1.57079632679;

        function initialize(cxIn, cyIn) { cx = cxIn; cy = cyIn; }

        // ---- Setters ----
        function setHandsColor(c)   { _handColor = c; }
        function setLumeColor(c)    { _lumeColor = c; }
        function setSecondsColor(c) { _secColor = c; }
        function setOutlineColor(c) { _outlineColor = c; }
        function setShowSeconds(b)  { _showSeconds = b; }

        function setHourSize(len, width, tipLen){ _hourLen=len; _hourW=width; _hourTipLen=tipLen; }
        function setMinuteSize(len, width, tipLen){ _minLen=len; _minW=width; _minTipLen=tipLen; }

        function draw(dc) {
            var t = Sys.getClockTime();
            if (t.sec != _lastSec) {
                _lastSec = t.sec;
                var h = t.hour % 12;
                var m = t.min;
                var s = t.sec;
                _angles = {
                    :hour => ((h + m/60.0 + s/3600.0) / 12.0) * TWO_PI - HALF_PI,
                    :min  => ((m + s/60.0) / 60.0) * TWO_PI - HALF_PI,
                    :sec  => (s / 60.0) * TWO_PI - HALF_PI
                };
            }

            _drawHour(dc, _angles[:hour]);
            _drawMinute(dc, _angles[:min]);
            if (_showSeconds) { _drawSecondMercedes(dc, _angles[:sec]); }

            // Center cap
            if (_showShadow) {
                dc.setColor(0x303030, Gfx.COLOR_TRANSPARENT);
                dc.fillCircle(cx + 1, cy + 1, 4);
            }
            dc.setColor(_handColor, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(cx, cy, 4);
            dc.setColor(_outlineColor, Gfx.COLOR_TRANSPARENT);
            dc.drawCircle(cx, cy, 4);
        }

        // ===== Hour/Minute (rectangular body + triangular tip) =====
        private function _drawHour(dc, ang) {
            _drawRectPlusTriangle(dc, ang, _hourLen, _hourW, _hourTipLen);
        }

        private function _drawMinute(dc, ang) {
            _drawRectPlusTriangle(dc, ang, _minLen, _minW, _minTipLen);
        }

        private function _drawRectPlusTriangle(dc, ang, fullLen, bodyW, tipLen) {
            // Neck (end of rectangle, start of triangle)
            var neckLen = fullLen - tipLen;

            // Build rectangular body from (center - tail) to neck
            _buildRect(_polyBody4, ang, neckLen, bodyW, 8 /*tail under cap*/);

            // Build triangle tip from neck to apex, symmetric about axis
            _buildTriangleTip(_polyTip3, ang, neckLen, tipLen, bodyW, _tipApexW);

            // Shadow pass
            if (_showShadow) {
                dc.setColor(0x303030, Gfx.COLOR_TRANSPARENT);
                var shBody = _offsetPoly(_polyBody4, 1, 1);
                var shTip  = _offsetPoly(_polyTip3, 1, 1);
                dc.fillPolygon(shBody);
                dc.fillPolygon(shTip);
            }

            // Fill body + tip
            dc.setColor(_handColor, Gfx.COLOR_TRANSPARENT);
            dc.fillPolygon(_polyBody4);
            dc.fillPolygon(_polyTip3);

            // Outline
            dc.setColor(_outlineColor, Gfx.COLOR_TRANSPARENT);
            dc.setPenWidth(1);
            _strokePoly(dc, _polyBody4);
            _strokePoly(dc, _polyTip3);

            // Lume inside rectangular body only (stop before triangle)
            var bodyLen = neckLen; // available length inside body
            if (_lumeWidthFrac > 0 && _lumeLenFrac > 0 && bodyLen > 0) {
                var lumeW   = (bodyW * _lumeWidthFrac);//Math.max(1, (bodyW * _lumeWidthFrac));
                var lumeLen = ((bodyLen - _lumeTipGapPx) * _lumeLenFrac);//Math.max(0, (bodyLen - _lumeTipGapPx) * _lumeLenFrac);
                // Lume toward tip, leaving _lumeTipGapPx before the neck
                _buildLumeInBody(_lume4, ang, neckLen, lumeLen, lumeW, 2 /*back gap*/, _lumeTipGapPx);
                dc.setColor(_lumeColor, Gfx.COLOR_TRANSPARENT);
                dc.fillPolygon(_lume4);
                dc.setColor(_outlineColor, Gfx.COLOR_TRANSPARENT);
                _strokePoly(dc, _lume4);
            }
        }

        // ===== Seconds with Mercedes roundel =====
        private function _drawSecondMercedes(dc, ang) {
            // Shaft
            _buildRect(_sec4, ang, _secLen, _secW, _secTail);
            if (_showShadow) {
                dc.setColor(0x303030, Gfx.COLOR_TRANSPARENT);
                var sh = _offsetPoly(_sec4, 1, 1);
                dc.fillPolygon(sh);
            }
            dc.setColor(_secColor, Gfx.COLOR_TRANSPARENT);
            dc.fillPolygon(_sec4);

            // Roundel near tip
            var ux = Math.cos(ang);
            var uy = Math.sin(ang);
            var tipX = cx + ux * _secLen;
            var tipY = cy + uy * _secLen;
            var rCx = tipX - ux * _secRoundelInset;
            var rCy = tipY - uy * _secRoundelInset;

            if (_showShadow) {
                dc.setColor(0x303030, Gfx.COLOR_TRANSPARENT);
                dc.fillCircle(rCx + 1, rCy + 1, _secRoundelRadius);
            }
            dc.setColor(_secColor, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(rCx, rCy, _secRoundelRadius);

            dc.setColor(_outlineColor, Gfx.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawCircle(rCx, rCy, _secRoundelRadius);

            // Tri-star
            dc.setPenWidth(1);
            for (var k = 0; k < 3; k++) {
                var a = ang + k * 2.0943951023931953; // 120°
                var ex = rCx + Math.cos(a) * _secTriStarLen;
                var ey = rCy + Math.sin(a) * _secTriStarLen;
                dc.drawLine(rCx, rCy, ex, ey);
            }
        }

        // ===== Geometry helpers =====

        // Flat rectangle aligned to 'ang', from (center - tail) to 'len'
        private function _buildRect(buf, ang, len, width, tail) {
            var ux = Math.cos(ang), uy = Math.sin(ang);
            var px = -uy,          py = ux;
            var halfW = width * 0.5;

            var tipX  = cx + ux * len;
            var tipY  = cy + uy * len;
            var baseX = cx - ux * tail;
            var baseY = cy - uy * tail;

            buf[0] = [ tipX + px * halfW,  tipY + py * halfW ];
            buf[1] = [ tipX - px * halfW,  tipY - py * halfW ];
            buf[2] = [ baseX - px * halfW, baseY - py * halfW ];
            buf[3] = [ baseX + px * halfW, baseY + py * halfW ];
        }

        // Triangle tip from neck (lenNeck) to apex (lenNeck+tipLen)
        // Neck width = bodyW; Apex width = tipApexW
        private function _buildTriangleTip(buf, ang, lenNeck, tipLen, bodyW, tipApexW) {
            var ux = Math.cos(ang), uy = Math.sin(ang);
            var px = -uy,          py = ux;

            var halfBody = bodyW * 0.5;
            var halfApex = 0.5;//Math.max(0.5, tipApexW * 0.5); // avoid degenerate

            var neckX = cx + ux * lenNeck;
            var neckY = cy + uy * lenNeck;
            var apexX = cx + ux * (lenNeck + tipLen);
            var apexY = cy + uy * (lenNeck + tipLen);

            // Points: apex, neck-right, neck-left
            buf[0] = [ apexX, apexY ];
            buf[1] = [ neckX + px * halfBody, neckY + py * halfBody ];
            buf[2] = [ neckX - px * halfBody, neckY - py * halfBody ];

            // If you want a *tiny* flat at the apex (non-zero width), expand buf[0] to two points:
            // replace with a very small flat using halfApex if needed.
        }

        // Lume inside rectangular body (no triangle): tip inset and small back gap
        private function _buildLumeInBody(buf, ang, neckLen, lumeLen, lumeW, backGap, tipGap) {
            var ux = Math.cos(ang), uy = Math.sin(ang);
            var px = -uy,          py = ux;
            var halfW = lumeW * 0.5;

            // Lume tip is before the neck by tipGap
            var lumeTipX = cx + ux * (neckLen - tipGap);
            var lumeTipY = cy + uy * (neckLen - tipGap);

            var lumeBaseX = lumeTipX - ux * lumeLen - ux * backGap;
            var lumeBaseY = lumeTipY - uy * lumeLen - uy * backGap;

            buf[0] = [ lumeTipX + px * halfW,  lumeTipY + py * halfW ];
            buf[1] = [ lumeTipX - px * halfW,  lumeTipY - py * halfW ];
            buf[2] = [ lumeBaseX - px * halfW, lumeBaseY - py * halfW ];
            buf[3] = [ lumeBaseX + px * halfW, lumeBaseY + py * halfW ];
        }

        // Simple shadow offset
        private function _offsetPoly(src, dx, dy) {
            var out = new [src.size()];
            for (var i = 0; i < src.size(); i++) {
                out[i] = [ (src[i][0]) + dx, (src[i][1]) + dy ];
            }
            return out;
        }

        private function _strokePoly(dc, pts) {
            for (var i = 0; i < pts.size(); i++) {
                var j = (i + 1) % pts.size();
                dc.drawLine(pts[i][0], pts[i][1], pts[j][0], pts[j][1]);
            }
        }
    }
    
    // ================================
    // Utc24RingDial150
    class Utc24RingDial {
        var cx; var cy;
        var sizePx = 188;

        // Ring geometry
        var num_dim = 6;
        var padEdgePx       = 6;
        var ringPenWidthPx  = 1;  

        // Small baseline tweak (helps optically center digits on many devices)
        var _hourBaselineNudgePx = -1;

        // Colors
        var ringColor      = 0xF1E9D2;

        // Highlight ring (floating circle around the current hour)
        // Fill is transparent; we stroke a ring.
        var highlightRingColor      = Gfx.COLOR_WHITE;
        var highlightRingPenPx      = 2;     // ring stroke thickness
        var highlightRingPadPx      = 2;     // extra radius beyond text box
        var highlightRingMinRadius  = 9;     // minimum ring radius (px)

        // ===== API =====
        function initialize(cxIn, cyIn) { cx = cxIn; cy = cyIn; }
        function setPosition(nx, ny)    { cx = nx;  cy = ny; }
        function setSize(px)            { sizePx = (px < 20) ? 20 : px; }

        function updateData() {
        // No persistent cache needed, redraw will reflect latest time
        // But method must exist for cadence system
        }

        // Highlight appearance
        function setHighlightRing(color, penPx, padPx, minRadiusPx) {
            highlightRingColor     = color;
            highlightRingPenPx     = (penPx < 1) ? 1 : penPx;
            highlightRingPadPx     = (padPx < 0) ? 0 : padPx;
            highlightRingMinRadius = (minRadiusPx < 2) ? 2 : minRadiusPx;
        }

        // ===== Draw =====
        function draw(dc as Gfx.Dc) {
            // Center the sizePx canvas
            var left = cx - sizePx/2.0;
            var top  = cy - sizePx/2.0;
            var ccx  = left + sizePx/2.0;
            var ccy  = top  + sizePx/2.0;
            var half = sizePx / 2.0;

            // Outer ring radius
            var rRing = half - padEdgePx - (ringPenWidthPx/2.0);
            if (rRing <= 0) { return; }

            // Text radius sits inside the shortest tick base
            var rText = (rRing - 1) - 10 - 2;

            // Current UTC hour (0..23)
            var utc = Time.Gregorian.utcInfo(Time.now(), Time.FORMAT_SHORT);
            var utcHour = utc.hour;

            for (var h2 = 0; h2 < 24; ++h2) {
                var isCurrent = (h2 == utcHour);
                var a2 = h2 / 24.0 * 2.0 * Math.PI - Math.PI/2.0;
                var tx = ccx + rText * Math.cos(a2);
                var ty = ccy + rText * Math.sin(a2);

                // Draw highlight ring behind/around the current hour (floating circle)
                if (isCurrent) {
                    var dims = [num_dim, num_dim];//dc.getTextDimensions(label, hourFont);
                    var halfW = dims[0] / 2.0;
                    var halfH = dims[1] / 2.0;
                    var estR  = Math.sqrt(halfW*halfW + halfH*halfH);
                    var ringR = estR + highlightRingPadPx;
                    if (ringR < highlightRingMinRadius) { ringR = highlightRingMinRadius; }

                    var oldPen = 1;// dc.getPenWidth();
                    dc.setColor(highlightRingColor, Gfx.COLOR_TRANSPARENT);
                    dc.setPenWidth(highlightRingPenPx);
                    dc.drawCircle(tx, ty, ringR);
                    dc.setPenWidth(oldPen);
                }
            }
        }
    }

    // ================================
    // Stress Plot
    class StressLineDial {
        var cx; var cy;
        
        // Display settings
        private var _sizePx = 125;      // overall width
        private var _heightPx = 100;    // explicit pixel height (NEW)

        // Scatter style
        private var _pointRadius = 5;
        private var _outlineWidth = 1;
        private var _outlineColor = Gfx.COLOR_BLACK;

        // Threshold colors
        private var _colorLow  = 0x004aad;
        private var _colorMid  = 0xf1e9d2;
        private var _colorHigh = 0xFFFF5757; 

        // Data management
        private var _periodMinutes = 120;
        private var _refreshSeconds = 30;
        private var _lastFetchTime = null;
        private var _vals = null;
        private var _validCount = 0;

        // Render settings
        private var _maxPoints = 10;
        private var _yMaxFixed = 100;

        // Cached downsampled data
        private var _cachedPoints = null;
        private var _cacheInvalid = true;
        
        function initialize(cxIn, cyIn) { 
            cx = cxIn; 
            cy = cyIn; 
        }

        function updateData() {
            _refreshData();
        }
        
        // ===== Setters =====
        function setPointStyle(radiusPx, outlineWidthPx, outlineColor) {
            _pointRadius  = (radiusPx < 1) ? 1 : radiusPx;
            _outlineWidth = (outlineWidthPx < 0) ? 0 : outlineWidthPx;
            _outlineColor = outlineColor;
        }

        function setThresholdColors(lowColor, midColor, highColor) {
            _colorLow  = lowColor;
            _colorMid  = midColor;
            _colorHigh = highColor;
        }

        function setRefreshSeconds(sec) { _refreshSeconds = (sec < 5) ? 5 : sec; }
        function setMaxPoints(n) { _maxPoints = (n < 2) ? 2 : n; }
        function setFixedRange(maxVal) { _yMaxFixed = (maxVal < 1) ? 100 : maxVal; }

        // Width setter (existing)
        function setSize(px) { _sizePx = (px < 40) ? 40 : px; }

        // Height setter (NEW)
        function setHeight(px) { _heightPx = (px < 20) ? 20 : px; }

        // ===== Drawing =====
        function draw(dc as Gfx.Dc) {
            var pad = 14;
            var rx = cx - _sizePx/2 + pad;
            var ry = cy - _heightPx/2 + pad;
            var rw = _sizePx - pad * 2;
            var rh = _heightPx - pad * 2;
            
            _refreshData();
            if (_cachedPoints == null || _cachedPoints.size() < 1) { return; }
            
            var npts   = _cachedPoints.size();
            var x0     = rx;
            var xRange = rw;
            var yMax   = _yMaxFixed.toFloat();

            dc.setPenWidth((_outlineWidth > 0) ? _outlineWidth : 1);

            for (var i = 0; i < npts; i++) {
                var v = _cachedPoints[i];
                if (v == null || v < 0) { continue; }
                if (v > yMax) { v = yMax; }

                var x = x0 + (xRange * (npts == 1 ? 0.5 : (i.toFloat() / (npts - 1))));
                var y = ry + rh - (rh * v / yMax);

                var fg;
                if (v <= 40) {
                    fg = _colorLow;
                } else if (v <= 70) {
                    fg = _colorMid;
                } else {
                    fg = _colorHigh;
                }

                dc.setColor(fg, Gfx.COLOR_TRANSPARENT);
                dc.fillCircle(x, y, _pointRadius);

                if (_outlineWidth > 0) {
                    dc.setColor(_outlineColor, Gfx.COLOR_TRANSPARENT);
                    dc.drawCircle(x, y, _pointRadius);
                }
            }

            dc.setPenWidth(1);
        }
        
        // ===== Data fetch / downsample =====
        private function _refreshData() {
            if (!(SH has :getStressHistory)) { return; }
            
            var now = Time.now();
            if (_lastFetchTime != null) {
                var age = now.value() - _lastFetchTime.value();
                if (age < _refreshSeconds) { return; }
            }
            
            _lastFetchTime = now;
            _cacheInvalid = true;
            
            var dur = new Time.Duration(_periodMinutes * 60);
            var opts = { :period => dur, :order => SH.ORDER_OLDEST_FIRST };
            
            var it;
            try { 
                it = SH.getStressHistory(opts); 
            } catch (e) { 
                return; 
            }
            
            if (it == null) { return; }
            
            var estimatedSize = _periodMinutes * 2;
            if (_vals == null || _vals.size() < estimatedSize) {
                _vals = new [estimatedSize];
            }
            
            _validCount = 0;
            var s = it.next();
            while (s != null && _validCount < _vals.size()) {
                var v = s.data;
                _vals[_validCount] = (v != null && v >= 0) ? v.toFloat() : -1.0;
                _validCount++;
                s = it.next();
            }
            
            if (_validCount > 0) {
                _downsampleData();
            }
        }
        
        private function _downsampleData() {
            if (!_cacheInvalid) { return; }

            if (_validCount <= _maxPoints) {
                _cachedPoints = _vals.slice(0, _validCount);
            } else {
                _cachedPoints = new [_maxPoints];
                _cachedPoints[0] = _vals[0];
                _cachedPoints[_maxPoints - 1] = _vals[_validCount - 1];
                
                var stride = (_validCount - 2).toFloat() / (_maxPoints - 2);
                for (var i = 1; i < _maxPoints - 1; i++) {
                    var idx = 1 + (stride * (i - 1)).toNumber();
                    if (idx >= _validCount - 1) { idx = _validCount - 2; }
                    _cachedPoints[i] = _vals[idx];
                }
            }
            _cacheInvalid = false;
        }
        
        // ===== Cleanup =====
        function cleanup() {
            _vals = null;
            _cachedPoints = null;
        }
    }

    //=================================
    // Datebox
    class ALangeBigDateSubdial120 {
        var cx; var cy; // Anchor: center of the entire group (weekday box above, two date boxes below)
        
        // Box dimensions
        private var _digW = 50;
        private var _digH = 45;
        private var _dayH = 27;

        // Spacing
        private var _digitGapPx = 6; // horizontal space between the two digit boxes (can be negative)

        // Colors
        private var _boxFill   = null;     // null = transparent
        private var _boxStroke = 0x202020;
        private var _textColor = 0x101010;
        private var _strokeWidth = 2;

        // Fonts
        private var _digitFont = Gfx.FONT_SMALL;
        private var _dayFont   = Gfx.FONT_TINY;

        // Cached date values
        private var _lastDay = -1;
        private var _cachedLeftStr  = "0";
        private var _cachedRightStr = "0";
        private var _cachedDayStr   = "Sunday";

        // Cached positions (top-left of each box)
        private var _positionsComputed = false;
        private var _dayBoxX = 0;  private var _dayBoxY = 0;
        private var _leftBoxX = 0; private var _leftBoxY = 0;
        private var _rightBoxX = 0;private var _rightBoxY = 0;

        // Weekday lookup
        private const WEEKDAYS = ["Sun.","Mon.","Tues.","Wed.","Thurs.","Fri.","Sat."];
        private const MONTH_TABLE = [0,3,2,5,0,3,5,1,4,6,2,4];

        function initialize(x, y) {
            cx = x; cy = y;
        }

        function updateData() {
            _lastDay = -1; // Force recompute in next draw
        }

        // === API methods ===
        function setPosition(x, y) {
            cx = x; cy = y;
            _positionsComputed = false;
        }

        // (Deprecated) Kept for compatibility; now a no-op (absolute positioning only).
        function setDatePlacement(angleDeg, radiusFrac) {
            _positionsComputed = false;
        }

        function setDigitFont(f) { _digitFont = f; }
        function setDayFont(f)   { _dayFont   = f; }

        function setBoxColors(fill, stroke) {
            _boxFill   = (fill == null || fill == Gfx.COLOR_TRANSPARENT) ? null : fill;
            _boxStroke = (stroke == null) ? Gfx.COLOR_TRANSPARENT : stroke;
        }

        function setBoxSizes(digW, digH, dayH) {
            _digW = (digW < 1) ? 1 : digW;
            _digH = (digH < 1) ? 1 : digH;
            _dayH = (dayH < 1) ? 1 : dayH;
            _positionsComputed = false;
        }

        // New: control the horizontal gap between the two digit boxes (allow slight negative for overlap)
        function setDigitGap(px) {
            _digitGapPx = (px < -10) ? -10 : px;
            _positionsComputed = false;
        }

        function setTextColor(c)    { _textColor   = c; }
        function setStrokeWidth(px) { _strokeWidth = (px < 0) ? 0 : px; }

        // === Draw ===
        function draw(dc as Gfx.Dc) {
            if (!_positionsComputed) { _computePositions(); }

            // Update cached date strings once per day
            var now = Time.now();
            var gi  = Time.Gregorian.info(now, Time.FORMAT_SHORT);

            if (gi.day != _lastDay) {
                _lastDay = gi.day;
                var d = gi.day;
                _cachedLeftStr  = (d < 10) ? "0" : (d / 10).toString();
                _cachedRightStr = (d % 10).toString();
                _cachedDayStr   = _getWeekday(gi.year, gi.month, gi.day);
            }

            var dayW = (_digW * 2) + _digitGapPx;

            // Text
            dc.setColor(_textColor, Gfx.COLOR_TRANSPARENT);

            dc.drawText(
                _dayBoxX + dayW/2, _dayBoxY + _dayH/2 - 2,
                _dayFont, _cachedDayStr,
                Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER
            );

            dc.drawText(
                _leftBoxX + _digW/2, _leftBoxY + _digH/2 - 3,
                _digitFont, _cachedLeftStr,
                Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER
            );

            dc.drawText(
                _rightBoxX + _digW/2, _rightBoxY + _digH/2 - 3,
                _digitFont, _cachedRightStr,
                Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER
            );
        }

        // Compute absolute positions using (cx, cy) as the group's center
        private function _computePositions() {
            var dayW   = (_digW * 2) + _digitGapPx; // total width including gap
            var totalH = _dayH + _digH;

            // Group top-left so that the whole assembly is centered at (cx, cy)
            var gx = cx - dayW/2;
            var gy = cy - totalH/2;

            // Day box (top)
            _dayBoxX = gx;
            _dayBoxY = gy;

            // Date boxes (bottom)
            _leftBoxX  = gx;
            _leftBoxY  = gy + _dayH;
            _rightBoxX = gx + _digW + _digitGapPx;
            _rightBoxY = gy + _dayH;

            _positionsComputed = true;
        }

        private function _getWeekday(y, m, d) {
            var yy = y;
            if (m < 3) { yy -= 1; }
            var idx = (yy + yy/4 - yy/100 + yy/400 + MONTH_TABLE[m - 1] + d) % 7;
            return WEEKDAYS[idx];
        }

        function cleanup() {
            _positionsComputed = false;
        }
    }

    //=================================
    // Moonphase
    class MoonPhaseSubdial {

        // Configuration/state
        private var _cx, _cy;
        private var _sizePx = null;
        private var _bitmapResId = Rez.Drawables.moonphase_moon;
        private var _bitmap = null;
        private var _angleOffsetDeg = 0.0;
        private var _isVisible = true;
        private var _phaseOverride = null;

        // Debug knobs
        private var _phaseDebugMultiplier = 1.0;
        private var _cycleDegrees = 180.0;

        // Cached values
        private var _lastAngleRad = 0.0;
        private var _lastPhaseMinute = -1;

        // Lunar constants
        private const SYNODIC_MONTH_DAYS = 29.530588853;
        private const NEW_MOON_REF_EPOCH = 947182440; // Jan 6, 2000 18:14:00 UTC
        private var _refMoment = new Time.Moment(NEW_MOON_REF_EPOCH);

        function initialize(cx, cy) {
            _cx = cx; _cy = cy;
        }

        function updateData() { _lastPhaseMinute = -1; }

        function setPosition(cx, cy)           { _cx = cx; _cy = cy; return self; }
        function setSize(sizePx)               { _sizePx = sizePx; return self; }
        function setBitmapResource(resId)      { _bitmapResId = resId; _bitmap = null; return self; }
        function setAngleOffsetDeg(off)        { _angleOffsetDeg = off.toFloat(); return self; }
        function setVisible(v)                 { _isVisible = (v == null) ? true : v; return self; }
        function setPhaseOverride(f)           { _phaseOverride = (f == null) ? null : _clamp01(f.toFloat()); return self; }
        function setPhaseDebugMultiplier(m)    { _phaseDebugMultiplier = (m <= 0) ? 1.0 : m; return self; }
        function setCycleDegrees(deg)          { _cycleDegrees = (deg <= 0) ? 180.0 : deg; return self; }

        // Load and prepare resources
        function onLayout(dc as Gfx.Dc) as Void {
            if (_bitmap == null) {
                var src = Ui.loadResource(_bitmapResId);
                var bw  = src.getWidth();
                var bh  = src.getHeight();

                var bbRef = Gfx.createBufferedBitmap({
                    :width         => bw,
                    :height        => bh,
                    :alphaBlending => Gfx.ALPHA_BLENDING_FULL
                });
                var bb  = bbRef.get();
                var bdc = bb.getDc();
                bdc.drawBitmap(0, 0, src);

                _bitmap = bb;
                src = null;
            }
        }

        function draw(dc as Gfx.Dc) as Void {
            if (!_isVisible) {return;}
            if (_bitmap == null) { onLayout(dc); if (_bitmap == null) {return;} }

            var now = Time.now();
            var currentMinute = Math.floor(now.value().toFloat() / 60.0).toNumber();

            if (_phaseOverride != null || currentMinute != _lastPhaseMinute) {
                _lastPhaseMinute = currentMinute;
                var phaseFraction = (_phaseOverride != null) ? _phaseOverride : _computePhaseFraction(now);
                _lastAngleRad = _mapPhaseToAngleRad(phaseFraction);
            }

            // These two offsets compensate for transparent padding or off-center art
            var DX = 0.0;  // shift left by 4 px (example)
            var DY = -54.0;  // shift down by 3 px (example)

            var bw = _bitmap.getWidth().toFloat();
            var bh = _bitmap.getHeight().toFloat();

            var scale = (_sizePx != null) ? (_sizePx.toFloat() / bw) : 1.0;
            if (scale <= 0) {scale = 1.0;}

            // Rotation around bitmap's own center
            var t = new Gfx.AffineTransform();
            t.translate(bw/2.0, bh/2.0);
            t.rotate(_lastAngleRad);
            t.translate(-bw/2.0, -bh/2.0);

            // Now apply your visual-center correction
            dc.drawBitmap2((_cx - bw/2.0) + DX, (_cy - bh/2.0) + DY, _bitmap, {
                :transform   => t,
                :filterMode  => Gfx.FILTER_MODE_BILINEAR
            });

        }

        // --- Internals ---
        private function _computePhaseFraction(now) {
            if (_refMoment == null || now == null) {return 0.0;}
            if (_refMoment.greaterThan(now)) {return 0.0;}

            var seconds = now.subtract(_refMoment).value().toFloat();
            var days    = seconds / 86400.0;
            var daysScaled = days * _phaseDebugMultiplier;
            var cycles      = daysScaled / SYNODIC_MONTH_DAYS;
            var wholeCycles = Math.floor(cycles);
            var remainder   = daysScaled - SYNODIC_MONTH_DAYS * wholeCycles;
            var frac        = remainder / SYNODIC_MONTH_DAYS;
            return _wrap01(frac);
        }

        private function _mapPhaseToAngleRad(f) {
            var ff = _wrap01(f);
            var angleDeg = 90.0 - _cycleDegrees * ff + _angleOffsetDeg;
            return Math.toRadians(angleDeg);
        }

        private function _clamp01(x) { return (x < 0.0) ? 0.0 : ((x > 1.0) ? 1.0 : x); }
        private function _wrap01(x) {
            var y = x;
            if (y >= 1.0 || y < 0.0) {
                var k = Math.floor(y);
                y = y - k;
            }
            return _clamp01(y);
        }
    }

    //=================================
    // Body Battery
    class BodyBatterySubdial45 {
        var cx = 0;
        var cy = 0;

        // Display sweep: 100% -> 180°, 0% -> 0° (counterclockwise left→right)
        private var _radius   = 135;
        private var _startDeg = 180;   // left side (100%)
        private var _sweepDeg = -180;  // rotate counterclockwise to right (0%)

        // Colors
        private var _outerColor = 0xFF202020;  // wider outer bar
        private var _innerColor = 0xFFF1E9D2;  // thinner inner bar

        // Geometry
        private var _handLengthFrac = 0.82;
        private var _outerWidthPx   = 6;
        private var _innerWidthPx   = 2;

        // Inner extends beyond outer for syringe look
        private var _outerLenScale  = 0.70;
        private var _innerLenScale  = 1.05;

        // Value cache & refresh
        private var _manualValue = null;
        private var _currentValue = null;
        private var _lastFetchTime = null;
        private var _refreshSeconds = 30;

        // Cached angle
        private var _lastAngleValue = -1;
        private var _cachedAngle = 0.0;

        private const DEG_TO_RAD = 0.017453292519943295;

        // ===== API =====
        function setPosition(x, y) { cx = x; cy = y; }
        function setSize(r)       { _radius = r; }
        function setRefreshSeconds(sec) { _refreshSeconds = (sec < 5) ? 5 : sec; }
        function setBarColors(outerColor, innerColor) { _outerColor = outerColor; _innerColor = innerColor; }
        function setBarWidths(outerPx, innerPx) {
            _outerWidthPx = (outerPx < 1) ? 1 : outerPx;
            _innerWidthPx = (innerPx < 1) ? 1 : innerPx;
        }
        function setHandLengthFrac(f) { _handLengthFrac = (f < 0.1) ? 0.1 : ((f > 1.0) ? 1.0 : f); }
        function setBarLengthScales(outerScale, innerScale) {
            _outerLenScale = (outerScale < 0.1) ? 0.1 : outerScale;
            _innerLenScale = (innerScale < 0.1) ? 0.1 : innerScale;
        }

        function updateData() { _refreshFromDevice(); }

        // Optional manual override (cleared by setValue(null))
        function setValue(v) {
            if (v == null) { _manualValue = null; }
            else {
                if (v < 0)   { v = 0; }
                if (v > 100) { v = 100; }
                _manualValue = v;
            }
        }

        function draw(dc) {
            var val = _manualValue;
            if (val == null) {
                _refreshFromDevice();
                val = (_currentValue == null) ? 50 : _currentValue;
            }

            if (val != _lastAngleValue) {
                _lastAngleValue = val;
                _cachedAngle = _angleForValue(val);
            }

            var len  = _radius * _handLengthFrac;
            var tipX = cx + len * Math.cos(_cachedAngle);
            var tipY = cy - len * Math.sin(_cachedAngle);

            _drawDoubleRectHand(dc, tipX, tipY, _cachedAngle);
        }

        // ===== Internals =====
        private function _angleForValue(v) {
            if (v < 0)   { v = 0; }
            if (v > 100) { v = 100; }

            // 100% = 180° (left), 0% = 0° (right), CCW rotation
            var deg = _startDeg - (v / 100.0) * 180.0;
            return deg * DEG_TO_RAD;
        }

        private function _refreshFromDevice() {
            var now = Time.now();
            if (_lastFetchTime != null) {
                var age = now.value() - _lastFetchTime.value();
                if (age < _refreshSeconds) { return; }
            }
            _lastFetchTime = now;

            if (!(SH has :getBodyBatteryHistory)) { return; }

            var dur  = new Time.Duration(90 * 60);
            var opts = { :period => dur, :order => SH.ORDER_NEWEST_FIRST };

            var it;
            try { it = SH.getBodyBatteryHistory(opts); } catch (e) { return; }
            if (it == null) { return; }

            var s = it.next();
            while (s != null) {
                var v = s.data;
                if (v != null) {
                    if (v < 0)   { v = 0; }
                    if (v > 100) { v = 100; }
                    _currentValue = v;
                    return;
                }
                s = it.next();
            }
        }

        private function _snap(n) { return n.toNumber(); }

        private function _rectPoly(x0, y0, x1, y1, hw) {
            var dx = x1 - x0;
            var dy = y1 - y0;
            var len = Math.sqrt(dx*dx + dy*dy);
            if (len <= 0.0001) { len = 0.0001; }

            var ux = dx / len;
            var uy = dy / len;
            var px = -uy;
            var py =  ux;

            var lx0 = x0 + (-hw)*px, ly0 = y0 + (-hw)*py;
            var rx0 = x0 + ( hw)*px, ry0 = y0 + ( hw)*py;
            var lx1 = x1 + (-hw)*px, ly1 = y1 + (-hw)*py;
            var rx1 = x1 + ( hw)*px, ry1 = y1 + ( hw)*py;

            return [
                [_snap(lx0), _snap(ly0)],
                [_snap(rx0), _snap(ry0)],
                [_snap(rx1), _snap(ry1)],
                [_snap(lx1), _snap(ly1)]
            ];
        }

        private function _drawDoubleRectHand(dc, tipX, tipY, ang) {
            var ux = Math.cos(ang);
            var uy = -Math.sin(ang);

            var baseX = cx;
            var baseY = cy;

            var totalLen = _radius * _handLengthFrac;

            // OUTER bar (shorter)
            var outerLen  = totalLen * _outerLenScale;
            var outerTipX = cx + outerLen * ux;
            var outerTipY = cy - outerLen * uy;

            var outerPoly = _rectPoly(baseX, baseY, outerTipX, outerTipY, (_outerWidthPx/2.0).toFloat());
            dc.setColor(_outerColor, Gfx.COLOR_TRANSPARENT);
            dc.fillPolygon(outerPoly);

            // INNER bar (longer)
            var innerLen  = totalLen * _innerLenScale;
            var innerTipX = cx + innerLen * ux;
            var innerTipY = cy - innerLen * uy;

            var innerPoly = _rectPoly(baseX, baseY, innerTipX, innerTipY, (_innerWidthPx/2.0).toFloat());
            dc.setColor(_innerColor, Gfx.COLOR_TRANSPARENT);
            dc.fillPolygon(innerPoly);
        }

        function cleanup() {
            _manualValue = null;
            _currentValue = null;
            _lastFetchTime = null;
        }
    }

    //=================================
    // Compass
    // class CompassRingDial {
    //     var cx;
    //     var cy;
    //     var innerRadiusPx = 80; // Radius of the inner subdial it wraps around
        
    //     // Ring geometry
    //     var ringThicknessPx = 20; // How thick the compass ring is
    //     var padEdgePx = 2;
    //     var ringPenWidthPx = 1;
        
    //     // Colors
    //     var ringColor = 0xF1E9D2;
    //     var tickColor = Gfx.COLOR_WHITE;
    //     var northTriangleColor = Gfx.COLOR_RED;
    //     var cardinalTextColor = Gfx.COLOR_WHITE;
        
    //     // Tick marks
    //     var majorTickLengthPx = 8;  // N, E, S, W markers
    //     var minorTickLengthPx = 4;  // Other degree markers
    //     var tickWidthPx = 1;
        
    //     // Heading cache
    //     var _currentHeading = 0; // Radians, 0 = North
    //     var _hasHeading = false;
        
    //     // Cardinal direction labels
    //     var cardinalLabels = ["N", "E", "S", "W"];
    //     var cardinalFont = Gfx.FONT_XTINY;
        
    //     // ===== API =====
        
    //     function initialize(cxIn, cyIn) {
    //         cx = cxIn;
    //         cy = cyIn;
    //     }
        
    //     function setPosition(nx, ny) {
    //         cx = nx;
    //         cy = ny;
    //     }
        
    //     function setInnerRadius(radiusPx) {
    //         innerRadiusPx = (radiusPx < 10) ? 10 : radiusPx;
    //     }
        
    //     function setRingThickness(thicknessPx) {
    //         ringThicknessPx = (thicknessPx < 8) ? 8 : thicknessPx;
    //     }
        
    //     function setColors(ring, tick, northTriangle, cardinalText) {
    //         ringColor = ring;
    //         tickColor = tick;
    //         northTriangleColor = northTriangle;
    //         cardinalTextColor = cardinalText;
    //     }
        
    //     function updateData() {
    //         // Get current heading from sensor
    //         var sensorInfo = Sensor.getInfo();
            
    //         if (sensorInfo has :heading && sensorInfo.heading != null) {
    //             // heading is in radians, 0 = North, clockwise
    //             _currentHeading = sensorInfo.heading;
    //             _hasHeading = true;
    //         } else {
    //             _hasHeading = false;
    //         }
    //     }
        
    //     // ===== Draw =====
        
    //     function draw(dc as Gfx.Dc) {
    //         var outerRadius = innerRadiusPx + ringThicknessPx;
    //         var midRadius = innerRadiusPx + (ringThicknessPx / 2.0);
            
    //         // Draw the ring background circle
    //         dc.setColor(ringColor, Gfx.COLOR_TRANSPARENT);
    //         dc.setPenWidth(ringThicknessPx);
    //         dc.drawCircle(cx, cy, midRadius);
            
    //         // Rotation offset based on heading
    //         // heading = 0 when user faces North, increases clockwise
    //         // We want the compass ring to rotate so north marker aligns with actual north
    //         // Since heading tells us which direction user faces, we rotate the ring
    //         // by the negative of the heading to keep north pointing to actual north
    //         var rotationOffset = 0;
    //         if (_hasHeading) {
    //             rotationOffset = _currentHeading;
    //         }
            
    //         // Draw degree markers and cardinal directions
    //         drawCompassMarkers(dc, midRadius, outerRadius, rotationOffset);
            
    //         // Draw north triangle (always points north)
    //         drawNorthTriangle(dc, outerRadius, rotationOffset);
    //     }
        
    //     // ===== Internal Drawing Methods =====
        
    //     function drawCompassMarkers(dc, midRadius, outerRadius, rotationOffset) {
    //         dc.setColor(tickColor, Gfx.COLOR_TRANSPARENT);
    //         dc.setPenWidth(tickWidthPx);
            
    //         // Draw markers every 30 degrees (12 total)
    //         for (var deg = 0; deg < 360; deg += 30) {
    //             var angleRad = degToRad(deg) + rotationOffset;
                
    //             // Determine if this is a cardinal direction (0, 90, 180, 270)
    //             var isCardinal = (deg % 90 == 0);
    //             var tickLength = isCardinal ? majorTickLengthPx : minorTickLengthPx;
                
    //             // Calculate tick mark positions
    //             var tickOuterRadius = outerRadius - padEdgePx;
    //             var tickInnerRadius = tickOuterRadius - tickLength;
                
    //             var x1 = cx + tickOuterRadius * Math.sin(angleRad);
    //             var y1 = cy - tickOuterRadius * Math.cos(angleRad);
    //             var x2 = cx + tickInnerRadius * Math.sin(angleRad);
    //             var y2 = cy - tickInnerRadius * Math.cos(angleRad);
                
    //             dc.drawLine(x1, y1, x2, y2);
                
    //             // Draw cardinal direction labels
    //             if (isCardinal) {
    //                 var labelRadius = tickInnerRadius - 4;
    //                 var tx = cx + labelRadius * Math.sin(angleRad);
    //                 var ty = cy - labelRadius * Math.cos(angleRad);
                    
    //                 var cardinalIndex = deg / 90;
    //                 var label = cardinalLabels[cardinalIndex];
                    
    //                 dc.setColor(cardinalTextColor, Gfx.COLOR_TRANSPARENT);
    //                 dc.drawText(tx, ty, cardinalFont, label, 
    //                         Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER);
    //             }
    //         }
    //     }
        
    //     function drawNorthTriangle(dc, outerRadius, rotationOffset) {
    //         // North triangle at top of ring (0 degrees)
    //         var northAngle = rotationOffset; // North position after rotation
            
    //         var triangleSize = 6;
    //         var triangleOffset = outerRadius + padEdgePx + 3;
            
    //         // Triangle points (pointing outward/upward toward north)
    //         var tipX = cx + triangleOffset * Math.sin(northAngle);
    //         var tipY = cy - triangleOffset * Math.cos(northAngle);
            
    //         // Calculate perpendicular angle for base of triangle
    //         var perpAngle = northAngle + Math.PI / 2.0;
            
    //         var baseLeftX = cx + (triangleOffset - triangleSize) * Math.sin(northAngle) 
    //                         + (triangleSize / 2.0) * Math.sin(perpAngle);
    //         var baseLeftY = cy - (triangleOffset - triangleSize) * Math.cos(northAngle) 
    //                         - (triangleSize / 2.0) * Math.cos(perpAngle);
            
    //         var baseRightX = cx + (triangleOffset - triangleSize) * Math.sin(northAngle) 
    //                             - (triangleSize / 2.0) * Math.sin(perpAngle);
    //         var baseRightY = cy - (triangleOffset - triangleSize) * Math.cos(northAngle) 
    //                             + (triangleSize / 2.0) * Math.cos(perpAngle);
            
    //         // Draw filled triangle
    //         dc.setColor(northTriangleColor, Gfx.COLOR_TRANSPARENT);
    //         dc.fillPolygon([
    //             [tipX, tipY],
    //             [baseLeftX, baseLeftY],
    //             [baseRightX, baseRightY]
    //         ]);
    //     }
        
    //     // ===== Utility =====
        
    //     function degToRad(degrees) {
    //         return degrees * Math.PI / 180.0;
    //     }
    // }
    class CompassRingDial {
        // Position and size
        var cx;
        var cy;
        var radiusPx = 100; // Radius of the compass ring


        // Style
        var ringColor = 0xCCCCCC;
        var tickColor = 0x999999;
        var northTriangleColor = 0xFF0000;
        var tickLength = 6;
        var tickWidth = 2;
        var tickCount = 36; // one tick every 10 degrees


        // Heading (in radians)
        var heading = 0.0;


        function initialize(x, y, r) {
            cx = x;
            cy = y;
            radiusPx = r;
        }


        function setHeading(rad) {
        heading = rad;
        }


        function draw(dc) {
        if (cx == null || cy == null) {return;}


        // Outer ring
        dc.setColor(ringColor, Gfx.COLOR_TRANSPARENT);
        dc.drawCircle(cx, cy, radiusPx);


        // Draw degree ticks
        for (var i = 0; i < tickCount; ++i) {
        var angle = (i / tickCount) * 2 * Math.PI - heading;
        var x1 = cx + (radiusPx - tickLength) * Math.cos(angle);
        var y1 = cy + (radiusPx - tickLength) * Math.sin(angle);
        var x2 = cx + radiusPx * Math.cos(angle);
        var y2 = cy + radiusPx * Math.sin(angle);
        dc.setColor(tickColor, Gfx.COLOR_TRANSPARENT);
        dc.setPenWidth(tickWidth);
        dc.drawLine(x1, y1, x2, y2);
        }


        // Draw red north triangle pointing to North (top at 0 radians)
        var northAngle = -heading;
        var r = radiusPx + 4;
        var tipX = cx + r * Math.cos(northAngle);
        var tipY = cy + r * Math.sin(northAngle);
        var baseLeftX = cx + (r - 8) * Math.cos(northAngle + Math.PI / 10);
        var baseLeftY = cy + (r - 8) * Math.sin(northAngle + Math.PI / 10);
        var baseRightX = cx + (r - 8) * Math.cos(northAngle - Math.PI / 10);
        var baseRightY = cy + (r - 8) * Math.sin(northAngle - Math.PI / 10);


        dc.setColor(northTriangleColor, Gfx.COLOR_TRANSPARENT);
        dc.fillPolygon([[tipX, tipY], [baseLeftX, baseLeftY], [baseRightX, baseRightY]]);
        }
    }

}