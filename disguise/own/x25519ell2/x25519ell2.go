// Package x25519ell2 takes the place of the package of lyrebird with that name, which is under the GPL: the App Store
// cannot give that out. It hides the keys of obfs4 among random bytes by the map Elligator 2 (RFC 9380, section 6.7.1).
package x25519ell2

import (
	"filippo.io/edwards25519"
	"filippo.io/edwards25519/field"
)

var (
	one = new(field.Element).One()
	// The coefficient of the curve: v² = u³ + 486662u² + u.
	a = new(field.Element).Mult32(one, 486662)
	// The eight points of small order. Keys without them all lie in one eighth of the curve, and a censor would notice.
	small = multiples([32]byte{
		0x26, 0xe8, 0x95, 0x8f, 0xc2, 0xb2, 0x27, 0xb0, 0x45, 0xc3, 0xf4, 0x89, 0xf2, 0xef, 0x98, 0xf0,
		0xd5, 0xdf, 0xac, 0x05, 0xd3, 0xc6, 0x33, 0x39, 0xb1, 0x38, 0x02, 0x88, 0x6d, 0x53, 0xfc, 0x05,
	})
)

func multiples(encoded [32]byte) (all [8]*edwards25519.Point) {
	p, err := new(edwards25519.Point).SetBytes(encoded[:])
	if err != nil {
		panic(err) // a constant
	}
	all[0] = edwards25519.NewIdentityPoint()
	for i := 1; i < len(all); i++ {
		all[i] = new(edwards25519.Point).Add(all[i-1], p)
	}
	return all
}

// ScalarBaseMult makes the public key and what stands for it on the wire. Every other key has nothing to stand for it:
// then it returns false, and another private key is to be tried. The tweak is a random byte.
func ScalarBaseMult(publicKey, representative, privateKey *[32]byte, tweak byte) bool {
	s, err := edwards25519.NewScalar().SetBytesWithClamping(privateKey[:])
	if err != nil {
		panic(err) // 32 bytes are never refused
	}
	p := new(edwards25519.Point).ScalarBaseMult(s)
	// X25519 drops the three lowest bits of the private key, and what they choose here drops out of the shared secret.
	p.Add(p, small[privateKey[0]&7])
	copy(publicKey[:], p.BytesMontgomery())

	u := element(*publicKey)
	over, under := u, new(field.Element).Add(u, a)
	// Two numbers lead to a key. Either is taken, or the choice would show.
	if tweak&1 == 1 {
		over, under = under, over
	}
	r, square := new(field.Element).SqrtRatio(new(field.Element).Negate(over), twice(under))
	if square == 0 {
		return false
	}
	// Of r and -r the smaller one: it takes 254 bits.
	r.Select(new(field.Element).Negate(r), r, twice(r).IsNegative())
	copy(representative[:], r.Bytes())
	representative[31] |= tweak & 0xc0
	return true
}

// RepresentativeToPublicKey gives the public key that the 32 bytes stand for. Any bytes stand for one.
func RepresentativeToPublicKey(publicKey, representative *[32]byte) {
	bytes := *representative
	bytes[31] &= 0x3f
	r := element(bytes)
	// u = -A / (1 + 2r²), and if there is no such point on the curve, -u - A.
	u := new(field.Element).Add(one, twice(new(field.Element).Square(r)))
	u.Multiply(new(field.Element).Negate(a), u.Invert(u))
	v := new(field.Element).Add(u, a)
	v.Add(v.Multiply(v, u), one)
	_, square := new(field.Element).SqrtRatio(v.Multiply(v, u), one)
	other := new(field.Element).Negate(new(field.Element).Add(u, a))
	copy(publicKey[:], u.Select(u, other, square).Bytes())
}

func twice(x *field.Element) *field.Element { return new(field.Element).Add(x, x) }

func element(bytes [32]byte) *field.Element {
	e, err := new(field.Element).SetBytes(bytes[:])
	if err != nil {
		panic(err) // 32 bytes are never refused
	}
	return e
}
