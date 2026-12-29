#include "connection.h"

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Networking.Connectivity.h>

using winrt::Windows::Networking::Connectivity::NetworkConnectivityLevel;
using winrt::Windows::Networking::Connectivity::NetworkCostType;
using winrt::Windows::Networking::Connectivity::NetworkInformation;

bool HasInternet() {
  try {
    const auto profile = NetworkInformation::GetInternetConnectionProfile();
    return profile && profile.GetNetworkConnectivityLevel() ==
                          NetworkConnectivityLevel::InternetAccess;
  } catch (const winrt::hresult_error&) {
    // Nobody knows, and most of the time there is.
    return true;
  }
}

bool IsConnectionFree() {
  try {
    const auto profile = NetworkInformation::GetInternetConnectionProfile();
    if (!profile) {
      return false;
    }
    // "Metered connection" in the settings of Windows makes it Fixed.
    const auto cost = profile.GetConnectionCost();
    return cost && cost.NetworkCostType() == NetworkCostType::Unrestricted &&
           !cost.Roaming();
  } catch (const winrt::hresult_error&) {
    return false;
  }
}
