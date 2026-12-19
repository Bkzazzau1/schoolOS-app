/// Nigeria's 36 states and the FCT, with the values the server stores
/// (apps/schools/places.py) - so schools can be found by where they are.
const nigerianStates = <(String, String)>[
  ('abia', 'Abia'),
  ('adamawa', 'Adamawa'),
  ('akwa_ibom', 'Akwa Ibom'),
  ('anambra', 'Anambra'),
  ('bauchi', 'Bauchi'),
  ('bayelsa', 'Bayelsa'),
  ('benue', 'Benue'),
  ('borno', 'Borno'),
  ('cross_river', 'Cross River'),
  ('delta', 'Delta'),
  ('ebonyi', 'Ebonyi'),
  ('edo', 'Edo'),
  ('ekiti', 'Ekiti'),
  ('enugu', 'Enugu'),
  ('fct', 'FCT Abuja'),
  ('gombe', 'Gombe'),
  ('imo', 'Imo'),
  ('jigawa', 'Jigawa'),
  ('kaduna', 'Kaduna'),
  ('kano', 'Kano'),
  ('katsina', 'Katsina'),
  ('kebbi', 'Kebbi'),
  ('kogi', 'Kogi'),
  ('kwara', 'Kwara'),
  ('lagos', 'Lagos'),
  ('nasarawa', 'Nasarawa'),
  ('niger', 'Niger'),
  ('ogun', 'Ogun'),
  ('ondo', 'Ondo'),
  ('osun', 'Osun'),
  ('oyo', 'Oyo'),
  ('plateau', 'Plateau'),
  ('rivers', 'Rivers'),
  ('sokoto', 'Sokoto'),
  ('taraba', 'Taraba'),
  ('yobe', 'Yobe'),
  ('zamfara', 'Zamfara'),
];

String nigerianStateLabel(String value) {
  for (final (key, label) in nigerianStates) {
    if (key == value) return label;
  }
  return '';
}
