import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class garmin_complication_moonphaseApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    // onStart() is called on application start up
    function onStart(state as Dictionary?) as Void {
    }

    // onStop() is called when your application is exiting
    function onStop(state as Dictionary?) as Void {
    }

    // Return the initial view of your application here
    function getInitialView() as [Views] or [Views, InputDelegates] {
        return [ new garmin_complication_moonphaseView() ];
    }

    // New app settings have been received so trigger a UI update
    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }

}

function getApp() as garmin_complication_moonphaseApp {
    return Application.getApp() as garmin_complication_moonphaseApp;
}