package x25519ell2

import (
	"crypto/rand"
	"encoding/hex"
	"math/big"
	"slices"
	"testing"

	"golang.org/x/crypto/curve25519"
)

// RFC 9380, appendix J.4.2: u[0] and the u coordinate of Q.
func TestTheMapIsThatOfTheStandard(t *testing.T) {
	prime := new(big.Int).Sub(new(big.Int).Lsh(big.NewInt(1), 255), big.NewInt(19))
	for _, pair := range [][2]string{
		{"608d892b641f0328523802a6603427c26e55e6f27e71a91a478148d45b5093cd", "51125222da5e763d97f3c10fcc92ea6860b9ccbbd2eb1285728f566721c1e65b"},
		{"46f5b22494bfeaa7f232cc8d054be68561af50230234d7d1d63d1d9abeca8da5", "7d56d1e08cb0ccb92baf069c18c49bb5a0dcd927eff8dcf75ca921ef7f3e6eeb"},
		{"235fe40c443766ce7e18111c33862d66c3b33267efa50d50f9e8e5d252a40aaa", "3fbe66b9c9883d79e8407150e7c2a1c8680bee496c62fabe4619a72b3cabe90f"},
	} {
		from, _ := new(big.Int).SetString(pair[0], 16)
		// The sign makes no difference, and on the wire there is room for 254 bits.
		if from.BitLen() > 254 {
			from.Sub(prime, from)
		}
		var representative, key [32]byte
		from.FillBytes(representative[:])
		slices.Reverse(representative[:])
		representative[31] |= 0xc0
		RepresentativeToPublicKey(&key, &representative)
		slices.Reverse(key[:])
		if got := hex.EncodeToString(key[:]); got != pair[1] {
			t.Errorf("%s instead of %s", got, pair[1])
		}
	}
}

func TestWhatStandsForAKeyGivesItBack(t *testing.T) {
	var theirs, private, public, clean, representative, back [32]byte
	rand.Read(theirs[:])
	their, _ := curve25519.X25519(theirs[:], curve25519.Basepoint)
	found, high, torsion := 0, map[byte]bool{}, map[byte]bool{}
	for range 400 {
		rand.Read(private[:])
		if !ScalarBaseMult(&public, &representative, &private, private[5]) {
			continue
		}
		found++
		high[representative[31]>>6] = true
		RepresentativeToPublicKey(&back, &representative)
		if back != public {
			t.Fatal("another key came back")
		}
		plain, _ := curve25519.X25519(private[:], curve25519.Basepoint)
		copy(clean[:], plain)
		torsion[private[0]&7] = torsion[private[0]&7] || clean != public
		ours, _ := curve25519.X25519(private[:], their)
		if other, _ := curve25519.X25519(theirs[:], public[:]); !slices.Equal(ours, other) {
			t.Fatal("the two sides have different secrets")
		}
	}
	if found < 130 || found > 270 || len(high) != 4 {
		t.Errorf("%d of 400 keys, %d of 4 kinds of the last byte", found, len(high))
	}
	for low := range byte(8) {
		if torsion[low] != (low != 0) {
			t.Errorf("the small part of %d", low)
		}
	}
}
