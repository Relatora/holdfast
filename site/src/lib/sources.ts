/** Whom the Holdfast server asks about the world, and for what. */
export const sources = [
  { name: 'U.S. Geological Survey', url: 'https://earthquake.usgs.gov/', gives: 'earthquakes, and alert levels of volcanoes in the United States' },
  { name: 'Aviation Weather Center', url: 'https://aviationweather.gov/', gives: 'volcanic ash, from the warnings sent to aircraft' },
  { name: 'Global Volcanism Program, Smithsonian Institution', url: 'https://volcano.si.edu/', gives: 'eruptions that have gone on for months or years' },
  { name: 'GDACS, of the United Nations and the European Commission', url: 'https://www.gdacs.org/', gives: 'storms, floods, droughts and large fires' },
  { name: 'U.S. Tsunami Warning Centers', url: 'https://www.tsunami.gov/', gives: 'tsunamis in the Pacific, the Caribbean and North America' },
  { name: 'U.S. National Weather Service', url: 'https://www.weather.gov/alerts', gives: 'severe weather in the United States' },
  { name: 'Environment and Climate Change Canada', url: 'https://weather.gc.ca/', gives: 'severe weather in Canada' },
  { name: 'World Meteorological Organization, Severe Weather Information Centre', url: 'https://severeweather.wmo.int/', gives: 'severe weather in other countries, as warned of by their own weather services' },
  { name: 'NOAA Space Weather Prediction Center', url: 'https://www.swpc.noaa.gov/', gives: 'solar storms' },
  { name: 'U.S. National Ice Center', url: 'https://usicecenter.gov/', gives: 'icebergs around Antarctica' },
  { name: 'National Snow and Ice Data Center, Sea Ice Index', url: 'https://doi.org/10.7265/a98x-0f50', gives: 'the ice on the sea' },
  { name: 'NOAA CoastWatch, with Copernicus Sentinel data and AVISO+ products', url: 'https://coastwatch.noaa.gov/', gives: 'how the sea flows' },
  { name: 'RIPE NCC Routing Information Service', url: 'https://www.ripe.net/ris', gives: 'the routing data that internet outages are worked out from' },
];
