import 'package:ccgram/ui/chat/photo_sweep.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a move of the sweep changed.
void expectChange(({List<int> choose, List<int> drop}) change, {List<int> choose = const [], List<int> drop = const []}) {
  expect(change.choose, choose, reason: 'chosen');
  expect(change.drop, drop, reason: 'let go');
}

void main() {
  group('which photo a finger is over', () {
    // 402 wide, four to a row, 2 between and around: tiles of 98, one every 100.
    int at(double x, double y, {double scrolled = 0}) => gridIndexAt(Offset(x, y), width: 402, scrolled: scrolled);

    test('by row and column', () {
      expect(at(10, 10), 0);
      expect(at(150, 10), 1);
      expect(at(399, 10), 3);
      expect(at(10, 150), 4);
      expect(at(250, 250), 10);
    });

    test('counting what has scrolled away', () {
      expect(at(10, 10, scrolled: 100), 4);
      expect(at(350, 60, scrolled: 250), 15);
    });

    test('off the sides and above the first row, the nearest', () {
      expect(at(-20, 10), 0);
      expect(at(500, 10), 3);
      expect(at(150, -30), 1);
    });
  });

  group('a sweep', () {
    test('chooses everything from where it started to where it is', () {
      final sweep = PhotoSweep(from: 5, before: {});
      expect(sweep.choosing, isTrue);
      expectChange(sweep.moveTo(5), choose: [5]);
      expectChange(sweep.moveTo(7), choose: [6, 7]);
      // Down a row: the rest of this row and the next up to the finger.
      expectChange(sweep.moveTo(11), choose: [8, 9, 10, 11]);
    });

    test('lets go of what it has left again', () {
      final sweep = PhotoSweep(from: 5, before: {});
      sweep.moveTo(9);
      expectChange(sweep.moveTo(6), drop: [7, 8, 9]);
    });

    test('turns round through its start', () {
      final sweep = PhotoSweep(from: 5, before: {});
      sweep.moveTo(7);
      final back = sweep.moveTo(2);
      expect(back.drop, [6, 7]);
      // Numbered from the start outwards.
      expect(back.choose, [4, 3, 2]);
    });

    test('leaves alone what was chosen before, and gives it back when it leaves', () {
      final sweep = PhotoSweep(from: 1, before: {3});
      expectChange(sweep.moveTo(4), choose: [1, 2, 4]);
      // 3 was chosen before the sweep: leaving it does not let go of it.
      expectChange(sweep.moveTo(2), drop: [4]);
    });

    test('started on a chosen photo lets go instead', () {
      final sweep = PhotoSweep(from: 2, before: {2, 3, 5});
      expect(sweep.choosing, isFalse);
      expectChange(sweep.moveTo(2), drop: [2]);
      expectChange(sweep.moveTo(5), drop: [3, 5]);
      // Back off 5: it is chosen again, as it was.
      expectChange(sweep.moveTo(4), choose: [5]);
    });
  });

  test('the grid moves under a finger held near an edge, faster the nearer', () {
    expect(sweepScrollSpeed(150, 300), 0);
    expect(sweepScrollSpeed(44, 300), 0);
    expect(sweepScrollSpeed(22, 300), lessThan(0));
    expect(sweepScrollSpeed(0, 300), lessThan(sweepScrollSpeed(22, 300)));
    expect(sweepScrollSpeed(290, 300), greaterThan(0));
    expect(sweepScrollSpeed(400, 300), sweepScrollSpeed(300, 300));
  });
}
