import Toybox.Application;
import Toybox.Graphics;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;
using Toybox.System as Sys;
using SimpleDials as SD;
using Toybox.Time as Time;
using Toybox.WatchUi as Ui;
using Toybox.Graphics as Gfx;
using Toybox.Application as App;
using Toybox.Sensor as Sensor;

class garmin_complication_moonphaseView extends WatchUi.WatchFace {
    var _isAwake = false;

    // Dial Backgrounds
    var _b_time;
    var _b_utc;
    var _b_datebox;
    var _bgLayer;

    // Subdials
    var _stepsdial;
    var _hands;
    var _bb;
    var _utc24;
    var _datebox;
    var _moon;
    var _stress;
    var _compass;
    var CompassActive;

    // Dial Masks
    var _moon_mask;

    // Positions
    var _cx;
    var _cy;
    var _apX = -115;
    var _apY = -42;

    // Fonts
    var fRoman;
    var fNumbers;
    var fDays;

    //Updates
    var _lastStepsUpdate = 0;
    var _lastDateUpdate = 0;
    var _lastStressUpdate = 0;
    var _lastUtcUpdate = 0;

    function initialize() {
        WatchFace.initialize();
    }

    function onSensorEvent(info as Sensor.Info) as Void {
        // not needed, heading is pulled in onUpdate
    }

    function onLayout(dc as Dc) as Void {
        _cx = dc.getWidth() / 2.0;
        _cy = dc.getHeight() / 2.0;

        fNumbers = App.loadResource(Rez.Fonts.Bodoni_Numbers);
        fDays    = App.loadResource(Rez.Fonts.Bodoni_Days);

        _b_time    = Ui.loadResource(Rez.Drawables.backgroundtime);

        _moon_mask = Ui.loadResource(Rez.Drawables.moonphase_apiture);

        _stepsdial = new SD.StepsSubdial(_cx, _cy);
        _stepsdial.onLayout(dc);

        _hands = new SD.HandsDial(_cx, _cy);
        _hands.setSecondsColor(0x000000);
        _hands.setOutlineColor(0xF1E9D2);
        _hands.setShowSeconds(true);

        _datebox = new SD.ALangeBigDateSubdial120(_cx + 65, _cy - 75);
        _datebox.setDayFont(fDays);
        _datebox.setDigitFont(fNumbers);
        _datebox.setBoxColors(null, 0x202020);
        _datebox.setBoxSizes(50, 45, 27);
        _datebox.setDigitGap(-5);

        _moon = new SD.MoonPhaseSubdial(_cx-77, _cy+18)
            .setBitmapResource(Rez.Drawables.moonphase_moon);
        _moon.onLayout(dc);

        _stress = new SD.StressLineDial(_cx-73, _cy +70);

        _bb = new SD.BodyBatterySubdial45();
        _bb.setPosition(_cx - 77, _cy - 35);
        _bb.setSize(55);
        _bb.setBarWidths(5,2);
        _bb.setBarColors(0xFFF1E9D2, 0xFFF1E9D2);

        _utc24 = new SD.Utc24RingDial(_cx - 75, _cy - 35);

        _compass = new SD.CompassRingDial(_cx, _cy, 88);
        _compass.initialize(_cx, _cy, 88); // Example radius for outer ring
    }

    function onShow() as Void {}

    function onHide() as Void {
        if (_stepsdial != null) { _stepsdial.cleanup(); }
        if (_moon != null && _moon has :cleanup) { _moon.cleanup(); }
        if (_bb != null) { _bb.cleanup(); }
        _bgLayer = null; // Free memory
        Sensor.setEnabledSensors([]);
    }

    function onUpdate(dc as Dc) as Void { 
        var now = Time.now().value(); // Current timestamp in seconds

        // --- Clear and Draw Static Background ---
        dc.setColor(Gfx.COLOR_BLACK, Gfx.COLOR_BLACK);
        dc.clear();

        // --- Steps Dial: Update every 30 seconds, draw every time ---
        if (_stepsdial != null) {
            if (now - _lastStepsUpdate >= 30) {
                _stepsdial.updateData(); // Your method to refresh internal step count
                _lastStepsUpdate = now;
            }
            _stepsdial.draw(dc);
        }

        if (_b_time != null) {
            dc.drawBitmap(-42, _apY, _b_time);
        }

        // --- Datebox + Moon: Update once per day, draw every time ---
        if (_datebox != null) {
            if (now - _lastDateUpdate >= 86400) {
                _datebox.updateData(); // Refresh date
                _moon.updateData();    // Refresh moon phase
                _lastDateUpdate = now;
            }
            _datebox.draw(dc);
        }

        if (_moon != null) {
            _moon.draw(dc);
        }

        if (_moon_mask != null) {
            dc.drawBitmap(-42, _apY, _moon_mask); // Static overlay
        }

        // --- Stress + BB: Update every 60 seconds, draw every time ---
        if (_stress != null) {
            if (now - _lastStressUpdate >= 60) {
                _stress.updateData(); // Refresh stress trendline
                _bb.updateData();     // Refresh body battery
                _lastStressUpdate = now;
            }
            _stress.draw(dc);
        }

        if (_bb != null) {
            _bb.draw(dc);
        }

        // --- UTC Ring: Update every hour, draw every time ---
        if (_utc24 != null) {
            if (now - _lastUtcUpdate >= 3600) {
                _utc24.updateData(); // Refresh hour hand position
                _lastUtcUpdate = now;
            }
            _utc24.draw(dc);
        }

        // --- Hands: Always updated and drawn every second ---
        if (_hands != null) {
            _hands.draw(dc);
        }

        if (_compass != null) {
            var posInfo = Position.getInfo();
            if (posInfo != null && posInfo[:heading] != null) {
                _compass.setHeading(posInfo[:heading]); // radians
            }
            _compass.draw(dc);
        } 
    }


    function onEnterSleep() as Void {
        _isAwake = false;
        if (_hands != null) { _hands.setShowSeconds(false); }

        //Sensor.disableSensorEvents();
    }

    function onExitSleep() as Void {
        _isAwake = true;
        if (_hands != null) { _hands.setShowSeconds(true); }
        Sensor.enableSensorEvents(method(:onSensorEvent));
        WatchUi.requestUpdate();
    }

    function onPartialUpdate(dc as Dc) as Void {
        var tInfo = Time.Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var sec = tInfo.sec;

        var w = dc.getWidth();
        var h = dc.getHeight();
        var r = ((w < h) ? w : h) / 2 - 8;

        var ang  = (sec / 60.0) * 2 * Math.PI;
        var dotX = (_cx + r * Math.cos(ang)).toNumber();
        var dotY = (_cy - r * Math.sin(ang)).toNumber();
        var dotR = 3;

        dc.setClip((dotX - 6).toNumber(), (dotY - 6).toNumber(), 12, 12);
        dc.setColor(Gfx.COLOR_BLACK, Gfx.COLOR_BLACK);
        dc.clear();

        dc.setColor(0x2C4D76, Gfx.COLOR_TRANSPARENT);
        dc.fillCircle(dotX, dotY, dotR);

        dc.setClip(0, 0, w, h);
    }

    function onPowerBudgetExceeded(dc as Dc) as Void {
        // Optional: skip to save power
    }
}