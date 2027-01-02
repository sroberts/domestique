package store

import (
	"context"
	"testing"
)

// The first user recorded stays the owner; only DOMESTIQUE_OWNER's
// SetBusOwner replaces them.
func TestBusOwnerIsFirstSeen(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()

	if u, err := s.BusUser(ctx); err != nil || u != "" {
		t.Fatalf("owner before anyone: %q, %v", u, err)
	}
	if ok, err := s.ClaimBusUser(ctx, ""); err != nil || ok {
		t.Fatalf("claimed by no one: %v, %v", ok, err)
	}
	if ok, err := s.ClaimBusUser(ctx, "alice"); err != nil || !ok {
		t.Fatalf("first claim: %v, %v", ok, err)
	}
	if ok, err := s.ClaimBusUser(ctx, "bob"); err != nil || ok {
		t.Fatalf("second claim: %v, %v", ok, err)
	}
	if err := s.SetBusIdentity(ctx, "bob", "https://domestique.example.ts.net"); err != nil {
		t.Fatal(err)
	}
	if u, _ := s.BusUser(ctx); u != "alice" {
		t.Fatalf("owner after a second user: %q", u)
	}
	// The address still follows the latest request.
	if o, _ := s.SyncState(ctx, KeyBusOrigin); o != "https://domestique.example.ts.net" {
		t.Fatalf("origin %q", o)
	}
	if err := s.SetBusOwner(ctx, "carol"); err != nil {
		t.Fatal(err)
	}
	if u, _ := s.BusUser(ctx); u != "carol" {
		t.Fatalf("configured owner: %q", u)
	}
}
