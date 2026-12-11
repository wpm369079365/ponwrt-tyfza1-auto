'use strict';
'require dom';

// honk full serves its dashboard directly on port 9527. Redirect the LuCI
// menu entry there so the embedded Web panel is reachable from LuCI.
return view.extend({
	render: function () {
		window.location.href = 'http://' + window.location.hostname + ':9527/';
		return dom.create('p', { 'class': 'spinner' }, _('Opening honk dashboard...'));
	}
});
