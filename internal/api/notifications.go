package api

import (
	"errors"
	"net/http"

	"domestique/internal/nudge"
)

// notificationsResp is which phone nudges are on, and whether Outpost can
// send them at all.
type notificationsResp struct {
	nudge.Settings
	// Available is false when Outpost's push service isn't there (no
	// gateway, or push not set up): the settings are kept but nothing goes.
	Available bool `json:"available"`
}

func (a *API) getNotifications(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, notificationsResp{Settings: nudge.Load(r.Context(), a.Store), Available: a.Push})
}

// putNotifications saves the whole set.
func (a *API) putNotifications(w http.ResponseWriter, r *http.Request) {
	var s nudge.Settings
	if !readJSON(w, r, &s) {
		return
	}
	if err := nudge.Save(r.Context(), a.Store, s); errors.Is(err, nudge.ErrEveningAt) {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	} else if err != nil {
		a.fail(w, r, err)
		return
	}
	a.getNotifications(w, r)
}
