import 'package:coach_companion/models/peer_rating.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Trainings-Link nutzt denselben Token wie der Trainer-Bewertungslink',
    () {
      expect(
        trainingPlanLink('abc123'),
        'https://klynovyj.github.io/coach_companion/training/#t=abc123',
      );
      expect(coachRatingLink('abc123'), contains('#t=abc123'));
    },
  );
}
