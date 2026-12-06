package id.homespace.app;

import android.os.Bundle;

import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(ParentalControlPlugin.class);
        super.onCreate(savedInstanceState);
        HsChannels.ensure(this);   // kanal chat / pemberitahuan / SOS dengan suara & getar
    }
}
