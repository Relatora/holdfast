/// What a search puts first when places are in more than one country.
///
/// By default that is your own country: a shop across a border may be the
/// closest and still be out of reach, or an hour in a queue away.
enum SearchOrder {
  myCountry('My country first', 'What is across a border comes after it, even when it is closer.'),
  closest('The closest first', 'Whichever country it is in.');

  const SearchOrder(this.label, this.description);
  final String label, description;

  static SearchOrder parse(String? name) => values.asNameMap()[name] ?? myCountry;
}
