import DomestiqueCore
import Foundation

/// Takes a Live Activity button's step in the app: on the session screen's
/// own model when it's open, so the screen moves with it, or on a model
/// loaded for the step when iOS woke the app just for the button. Either way
/// the step is written to the LocalStore and queued for the server exactly
/// as a tap on the screen would be, and the Live Activity is updated before
/// the intent returns, since iOS may suspend the app right after.
@MainActor
enum SessionSteps {
    static func install(app: AppModel, activity: SessionActivityController) {
        SessionActivitySteps.perform = { step, id in
            await run(step, id, app: app, activity: activity)
        }
    }

    static func run(_ step: SessionActivityStep, _ id: String, app: AppModel, activity: SessionActivityController) async {
        let model: SessionModel
        if let open = SessionModel.loaded(id) {
            model = open
        } else {
            model = SessionModel(id: id, app: app)
            await model.load()
        }
        guard model.status == .live, let w = model.w else {
            // Finished or gone: the activity shouldn't be showing.
            await activity.ended(id)
            return
        }
        switch step {
        case .setDone:
            switch w.cursor.phase {
            case .active:
                await model.finishSet()
            case .ready, .rest:
                // Lifted without tapping Start set: logged with the time it
                // most likely took, not as a zero-length tap.
                await model.logLifted()
            case .last:
                break
            }
        case .skipRest:
            guard w.cursor.phase == .rest else { break }
            await model.startSet()
        }
        if let state = model.w?.liveState(bpm: model.bpm) {
            await activity.update(state)
        }
    }
}
